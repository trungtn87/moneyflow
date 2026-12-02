import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyflow/backup.dart';
import 'package:moneyflow/finance.dart';
import 'package:moneyflow/insights.dart';
import 'package:moneyflow/planning.dart';
import 'package:moneyflow/store.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'SQLCipher protects a database reopened without the correct key',
    () async {
      final folder = Directory.systemTemp.createTempSync('moneyflow-test-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/test.sqlite');
      const key =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final store = MoneyStore(
        NativeDatabase(
          file,
          setup: (db) {
            expect(db.select('PRAGMA cipher_version'), isNotEmpty);
            db.execute('PRAGMA key = "x\'$key\'"');
          },
        ),
      );
      await store.addBook('Dữ liệu kiểm thử');
      await store.close();
      expect(
        ascii.decode(
          file.readAsBytesSync().take(16).toList(),
          allowInvalid: true,
        ),
        isNot(contains('SQLite format')),
      );
      final raw = sqlite3.open(file.path);
      expect(
        () => raw.select('SELECT * FROM books'),
        throwsA(isA<SqliteException>()),
      );
      raw.close();
    },
  );

  test(
    'recurring end-of-month date, concurrent retry and cloud replay',
    () async {
      final store = MoneyStore.memory();
      final target = MoneyStore.memory();
      addTearDown(store.close);
      addTearDown(target.close);
      await store.addBook('Kiểm thử');
      final book = (await store.books()).single['id'] as String;
      final source = await store.addAccount(
        book,
        'Tiền mặt',
        AccountKind.cash,
        initial: 500,
      );
      const start = '2024-01-31';
      await store.saveItem('recurring', book, {
        'name': 'Hóa đơn',
        'start': start,
        'frequency': 'month',
        'amount': 100,
        'operation': 'expense',
        'automatic': true,
        'automatic_from': start,
        'source': source,
      });
      expect(occurrenceDate(start, 'month', 1), '2024-02-29');
      expect(occurrenceDate(start, 'month', 2), '2024-03-31');
      final counts = await Future.wait([
        generateDue(store, through: '2024-03-31'),
        generateDue(store, through: '2024-03-31'),
      ]);
      expect(counts[0] + counts[1], 3);
      final mutations = await store.backupEvents();
      final events = [
        for (var i = 0; i < mutations.length; i++)
          {'cursor': '${i + 1}', 'mutation': mutations[i]},
      ];
      await target.receiveEvents(
        events.take(3).toList(),
        '3',
        finalPage: false,
      );
      expect(await target.books(), isEmpty);
      await target.receiveEvents(
        events.skip(3).toList(),
        '${events.length}',
        finalPage: true,
      );
      await target.receiveEvents(
        events.skip(3).toList(),
        '${events.length}',
        finalPage: true,
      );
      expect(FinancialSummary(await target.totals()).money, 200);
      expect(FinancialSummary(await target.totals()).expense, 300);
    },
  );

  test('encrypted backup has checksum, rejects wrong password and restores transactionally', () async {
    final folder = Directory.systemTemp.createTempSync('moneyflow-transfer-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final store = _encryptedStore(folder, 'legacy', '01');
    final target = _encryptedStore(folder, 'current', '02');
    addTearDown(store.close);
    addTearDown(target.close);
    await store.addBook('Kiểm thử');
    final book = (await store.books()).single['id'] as String;
    final source = await store.addAccount(
      book,
      'Tiền',
      AccountKind.cash,
      initial: 123,
    );
    final tx = await store.record(Operation.expense, 20, source);
    await store.revise(tx, amount: 23);
    final debt = await store.addAccount(
      book,
      'Khoản vay',
      AccountKind.payable,
      initial: 80,
      details: {'name': 'Khoản vay', 'due': '2027-01-31'},
    );
    await store.record(Operation.repay, 20, source, counterpart: debt);
    await store.saveItem('budget', book, {'name': 'Chi tiêu', 'amount': 50});
    await store.saveItem('recurring', book, {
      'name': 'Hóa đơn',
      'start': '2027-01-31',
      'frequency': 'month',
      'amount': 10,
      'operation': 'expense',
      'source': source,
    });
    await store.setSetting('notifications', 'yes');
    await store.setSetting('biometric', 'yes');
    const codec = BackupCodec();
    final events = await store.backupEvents();
    final plain = await codec.encode(events);
    final json = jsonDecode(utf8.decode(plain)) as DataRowMap;
    json['sha256'] = 'wrong';
    await expectLater(
      codec.decode(utf8.encode(jsonEncode(json))),
      throwsFormatException,
    );
    final backup = File('${folder.path}/transfer.mfbackup');
    await backup.writeAsBytes(
      await codec.encode(events, passphrase: 'synthetic passphrase'),
    );
    final encrypted = await backup.readAsBytes();
    await expectLater(
      codec.decode(encrypted, passphrase: 'invalid password'),
      throwsA(anything),
    );
    final restored = await codec.decode(
      encrypted,
      passphrase: 'synthetic passphrase',
    );
    final broken = [
      ...restored,
      {...restored.last, 'id': 'invalid'},
    ];
    await expectLater(target.restoreEvents(broken), throwsFormatException);
    expect(await target.books(), isEmpty);
    await target.restoreEvents(restored);
    final summary = FinancialSummary(await target.totals());
    expect(summary.money, 80);
    expect(summary.payable, 60);
    expect(summary.expense, 23);
    expect(await target.backupEvents(), events);
    expect(await target.items('budget'), await store.items('budget'));
    expect(await target.items('recurring'), await store.items('recurring'));
    expect(
      outstandingDueDetails(
        await target.accounts(),
        await target.items('account_details'),
      ).single['due'],
      '2027-01-31',
    );
    expect(await target.setting('notifications'), isNull);
    expect(await target.setting('biometric'), isNull);
    expect(await store.setting('notifications'), 'yes');
    expect(await target.restoreEvents(restored), 0);
    expect(FinancialSummary(await target.totals()).money, 80);
  });

  test('restore merges books, skips existing events and rolls back conflicting history', () async {
    final target = MoneyStore.memory();
    final imported = MoneyStore.memory();
    addTearDown(target.close);
    addTearDown(imported.close);
    await target.addBook('Cá nhân');
    final localBook = (await target.books()).single['id'] as String;
    await target.addAccount(
      localBook,
      'Tiền mặt',
      AccountKind.cash,
      initial: 500,
    );
    await imported.addBook('Gia đình');
    final importedBook = (await imported.books()).single['id'] as String;
    await imported.addAccount(
      importedBook,
      'Ngân hàng',
      AccountKind.bank,
      initial: 1200,
    );
    final events = await imported.backupEvents();
    final known = (await target.backupEvents()).first;
    final conflict = {
      ...known,
      'data': {...(known['data'] as DataRowMap), 'name': 'Tên khác'},
    };
    await expectLater(
      target.restoreEvents([...events, conflict]),
      throwsStateError,
    );
    expect(await target.books(), hasLength(1));
    expect(FinancialSummary(await target.totals()).money, 500);
    expect(await target.restoreEvents(events), events.length);
    expect(await target.restoreEvents(events), 0);
    expect(await target.books(), hasLength(2));
    expect(FinancialSummary(await target.totals()).money, 1700);
  });

  test('CSV preview quarantines duplicates and validates dates', () async {
    final store = MoneyStore.memory();
    addTearDown(store.close);
    await store.addBook('Test');
    final book = (await store.books()).single['id'] as String;
    final source = await store.addAccount(book, 'Tiền', AccountKind.cash);
    final raw =
        'date,operation,amount,account_id,category,note,id\n'
        '2025-01-01,expense,12,$source,Khác,test,\n'
        '2025-01-01,expense,12,$source,Khác,test,\n'
        '2025-02-30,expense,12,$source,Khác,test,\n';
    final preview = previewCsv(raw, await store.accounts(), []);
    expect(
      (preview.valid.length, preview.duplicates, preview.invalid),
      (1, 1, 1),
    );
    expect(await store.importRecords(preview.valid), 1);
    expect(await store.importRecords(preview.valid), 0);
  });
  test('monthly installment estimates allocate all principal without rounding loss', () {
    final schedule = installmentPlan(
      firstDue: '2024-01-31',
      principal: 1000,
      periods: 3,
      basisPoints: 1200,
      method: 'Dư nợ giảm dần',
    );
    expect(schedule.map((row) => row.date), [
      '2024-01-31',
      '2024-02-29',
      '2024-03-31',
    ]);
    expect(schedule.map((row) => row.principal), [334, 333, 333]);
    expect(schedule.map((row) => row.interest), [10, 7, 3]);
  });
  test(
    'cash forecast includes card settlement once and preserves refund sign',
    () {
      final charge = {'operation': 'expense', 'amount': 1000};
      final refund = {'operation': 'refund', 'amount': 200};
      final payment = {'operation': 'payCard', 'amount': 800};
      expect(expectedMoneyFlow(charge, source: AccountKind.card), 0);
      expect(expectedMoneyFlow(refund, source: AccountKind.card), 0);
      expect(expectedMoneyFlow(payment, source: AccountKind.bank), -800);
      expect(expectedMoneyFlow(refund, source: AccountKind.bank), 200);
    },
  );
  test('settling debt removes its due date from account reminders', () async {
    final store = MoneyStore.memory();
    addTearDown(store.close);
    await store.addBook('Cá nhân');
    final book = (await store.books()).single['id'] as String;
    final bank = await store.addAccount(
      book,
      'Ngân hàng',
      AccountKind.bank,
      initial: 1000,
    );
    final debt = await store.addAccount(
      book,
      'Khoản vay',
      AccountKind.payable,
      initial: 200,
      details: {'name': 'Khoản vay', 'due': '2027-01-31'},
    );
    final details = await store.items('account_details');
    expect(
      outstandingDueDetails(
        await store.accounts(),
        details,
      ).map((row) => row['id']),
      [debt],
    );
    await store.record(Operation.repay, 50, bank, counterpart: debt);
    expect(
      outstandingDueDetails(
        await store.accounts(),
        details,
      ).map((row) => row['id']),
      [debt],
    );
    await store.record(Operation.repay, 150, bank, counterpart: debt);
    expect(outstandingDueDetails(await store.accounts(), details), isEmpty);
  });
}

MoneyStore _encryptedStore(Directory folder, String name, String keyByte) {
  final key = List.filled(32, keyByte).join();
  return MoneyStore(
    NativeDatabase(
      File('${folder.path}/$name.sqlite'),
      setup: (db) {
        expect(db.select('PRAGMA cipher_version'), isNotEmpty);
        db.execute('PRAGMA key = "x\'$key\'"');
      },
    ),
  );
}
