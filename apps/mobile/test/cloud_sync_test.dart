import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneyflow/cloud.dart';
import 'package:moneyflow/finance.dart';
import 'package:moneyflow/store.dart';
import 'package:sqlite3/sqlite3.dart';

const endpoint = 'https://moneyflow.example.test';
const testKey =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

http.Response response(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

class SyncTransport {
  final events = <DataRowMap>[];
  bool dropPushResponse = false;
  bool dropLastPullResponse = false;
  bool sendEmptyFinalPage = false;

  http.Response handle(http.Request request) {
    switch (request.url.path) {
      case '/ready':
        return response({'syncProtocol': 2});
      case '/v1/sync/push':
        final mutations = (jsonDecode(request.body)['mutations'] as List)
            .cast<DataRowMap>();
        final results = <DataRowMap>[];
        for (final mutation in mutations) {
          var index = events.indexWhere(
            (event) => event['id'] == mutation['id'],
          );
          if (index < 0) {
            index = events.length;
            events.add(mutation);
          } else {
            expect(mutation, events[index]);
          }
          results.add({
            'status': 'accepted',
            'id': mutation['id'],
            'cursor': '${index + 1}',
          });
        }
        if (dropPushResponse) {
          dropPushResponse = false;
          throw http.ClientException('connection lost after push');
        }
        return response({'results': results});
      case '/v1/sync/pull':
        final after = int.parse(request.url.queryParameters['cursor']!);
        if (dropLastPullResponse && after == events.length) {
          dropLastPullResponse = false;
          throw http.ClientException('connection lost before final page');
        }
        return response({
          'events': [
            for (var i = after; i < events.length; i++)
              {'cursor': '${i + 1}', 'mutation': events[i]},
          ],
          'cursor': '${events.length}',
          'hasMore': sendEmptyFinalPage && after < events.length,
        });
      case '/v1/devices/device':
        expect(request.method, 'DELETE');
        return http.Response('', 204);
    }
    fail('Unexpected route');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      'database_key': testKey,
      'cloud_endpoint': endpoint,
      'cloud_session': 'device-session',
      'cloud_email': 'owner@example.test',
      'cloud_device': 'device',
    });
  });

  test(
    'SQLCipher upgrade keeps pre-migration backup and syncs the v1 outbox',
    () async {
      final folder = await Directory.systemTemp.createTemp('moneyflow-sync-');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/moneyflow.db';
      final store = MoneyStore.onDevice(databasePath: path);
      await store.addBook('Sổ kiểm thử');
      final book = (await store.books()).single['id'] as String;
      final cash = await store.addAccount(
        book,
        'Tiền mặt',
        AccountKind.cash,
        initial: 500,
      );
      await store.record(Operation.expense, 70, cash);
      final original = await store.backupEvents();
      await store.write('DROP INDEX transactions_counterpart', []);
      await store.write('DROP INDEX transactions_effective_opening', []);
      await store.write('PRAGMA user_version=1', []);
      await store.close();

      final upgraded = MoneyStore.onDevice(databasePath: path);
      addTearDown(upgraded.close);
      expect(await upgraded.backupEvents(), original);
      expect(FinancialSummary(await upgraded.totals()).money, 430);

      final backup = sqlite3.open('$path.pre-v3');
      expect(
        () => backup.select('SELECT count(*) FROM outbox'),
        throwsA(isA<SqliteException>()),
      );
      backup.close();
      final encryptedBackup = sqlite3.open('$path.pre-v3');
      addTearDown(encryptedBackup.close);
      encryptedBackup.execute('PRAGMA key = "x\'$testKey\'"');
      expect(
        encryptedBackup.select('PRAGMA user_version').single['user_version'],
        1,
      );
      expect(
        encryptedBackup.select('SELECT count(*) AS n FROM outbox').single['n'],
        original.length,
      );

      final transport = SyncTransport()..dropPushResponse = true;
      final first = SyncService(
        upgraded,
        apiUrl: endpoint,
        client: MockClient((request) async => transport.handle(request)),
      );
      addTearDown(first.dispose);
      await first.sync();
      expect(first.status.value.state, SyncState.offline);
      expect(await upgraded.pendingCount(), original.length);
      expect(transport.events.length, original.length);

      await first.sync(force: true);
      expect(first.status.value.state, SyncState.done);
      expect(await upgraded.pendingCount(), 0);
      expect(transport.events.length, original.length);
      expect(await upgraded.backupEvents(), original);

      await first.signOut();
      expect(await first.linkedEmail(), isNull);
      expect(await upgraded.backupEvents(), original);
    },
  );

  test(
    'new device resumes after a partial pull and an empty final page',
    () async {
      final source = MoneyStore.memory();
      addTearDown(source.close);
      await source.addBook('Sổ kiểm thử');
      final book = (await source.books()).single['id'] as String;
      final cash = await source.addAccount(
        book,
        'Tiền mặt',
        AccountKind.cash,
        initial: 500,
      );
      final debt = await source.addAccount(
        book,
        'Khoản vay',
        AccountKind.payable,
        initial: 180,
      );
      await source.record(Operation.repay, 40, cash, counterpart: debt);
      final transport = SyncTransport()
        ..events.addAll(await source.backupEvents())
        ..sendEmptyFinalPage = true
        ..dropLastPullResponse = true;

      final target = MoneyStore.memory();
      addTearDown(target.close);
      final first = SyncService(
        target,
        apiUrl: endpoint,
        client: MockClient((request) async => transport.handle(request)),
      );
      await first.sync();
      expect(first.status.value.state, SyncState.offline);
      expect(await target.books(), isEmpty);
      expect(await target.setting('sync_cursor'), '${transport.events.length}');
      first.dispose();

      final restarted = SyncService(
        target,
        apiUrl: endpoint,
        client: MockClient((request) async => transport.handle(request)),
      );
      addTearDown(restarted.dispose);
      await restarted.sync();
      expect(restarted.status.value.state, SyncState.done);
      expect(await target.totals(), await source.totals());
      expect(await target.debtBalance(debt), 140);
      expect(await target.backupEvents(), await source.backupEvents());
    },
  );
}
