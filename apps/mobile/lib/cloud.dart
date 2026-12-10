import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'finance.dart';
import 'main.dart';
import 'store.dart';

const cloudEndpoint = String.fromEnvironment('MONEYFLOW_API_URL');

const cloudConfigured = cloudEndpoint != '';

final syncProvider = Provider<SyncService>((ref) {
  final service = SyncService(ref.watch(storeProvider));
  ref.onDispose(service.dispose);
  return service;
});

enum SyncState { local, active, done, offline, failed, expired, conflict }

class SyncStatus {
  const SyncStatus(this.state, {this.last});
  final SyncState state;
  final String? last;
}

class SyncFailure implements Exception {
  const SyncFailure(this.status);
  final int status;
}

class SyncService {
  SyncService(this.store, {http.Client? client, String apiUrl = cloudEndpoint})
    : client = client ?? http.Client(),
      endpoint = Uri.parse(apiUrl);
  final MoneyStore store;
  final http.Client client;
  final status = ValueNotifier(const SyncStatus(SyncState.local));
  final Uri endpoint;
  Timer? retry;
  int failures = 0, _sessionGeneration = 0;
  bool running = false, disposed = false, signingOut = false;

  Future<DataRowMap> _request(
    String verb,
    String path, {
    DataRowMap? body,
    String? token,
    Map<String, String>? query,
  }) async {
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw const SyncFailure(503);
    }
    final uri = endpoint.replace(path: path, queryParameters: query);
    final request = http.Request(verb, uri)..followRedirects = false;
    request.headers['accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncFailure(response.statusCode);
    }
    return response.body.isEmpty
        ? {}
        : jsonDecode(utf8.decode(response.bodyBytes)) as DataRowMap;
  }

  Future<String?> _linkedToken() async {
    if (await secureStorage.read(key: 'cloud_endpoint') !=
        endpoint.toString()) {
      return null;
    }
    return secureStorage.read(key: 'cloud_session');
  }

  Future<String?> linkedEmail() async {
    if (await _linkedToken() == null) return null;
    return secureStorage.read(key: 'cloud_email');
  }

  Future<void> _checkProtocol() async {
    if ((await _request('GET', '/ready'))['syncProtocol'] != 2) {
      throw const SyncFailure(426);
    }
  }

  Future<void> requestCode(String email) async {
    await _checkProtocol();
    await _request('POST', '/v1/auth/code', body: {'email': email});
  }

  Future<void> link(String email, String otp, String name) async {
    await _checkProtocol();
    final boundEndpoint = await store.setting('cloud_origin');
    if (boundEndpoint != null && boundEndpoint != endpoint.toString()) {
      throw StateError('Dữ liệu đang liên kết với máy chủ đồng bộ khác.');
    }
    var device = await secureStorage.read(key: 'cloud_device');
    if (device == null) {
      device = ids.v4();
      await secureStorage.write(key: 'cloud_device', value: device);
    }
    final result = await _request(
      'POST',
      '/v1/auth/session',
      body: {
        'email': email,
        'otp': otp,
        'deviceId': device,
        'deviceName': name,
      },
    );
    try {
      await store.bindCloud(result['userId'] as String, endpoint.toString());
    } on StateError {
      await _request(
        'DELETE',
        '/v1/devices/$device',
        token: result['token'] as String,
      );
      rethrow;
    }
    await secureStorage.delete(key: 'cloud_session');
    await secureStorage.write(key: 'cloud_email', value: email);
    await secureStorage.write(
      key: 'cloud_endpoint',
      value: endpoint.toString(),
    );
    await secureStorage.write(
      key: 'cloud_session',
      value: result['token'] as String,
    );
    failures = 0;
    await sync(force: true);
  }

  void _status(SyncState state, String? last) {
    if (!disposed) status.value = SyncStatus(state, last: last);
  }

  Future<void> sync({bool force = false}) async {
    if (endpoint.host.isEmpty ||
        running ||
        signingOut ||
        disposed ||
        (!force &&
            ((retry?.isActive ?? false) ||
                status.value.state == SyncState.expired))) {
      return;
    }
    retry?.cancel();
    running = true;
    final generation = _sessionGeneration;
    bool stopped() =>
        disposed || signingOut || generation != _sessionGeneration;
    String? last;
    try {
      final token = await _linkedToken();
      last = await store.setting('sync_last');
      if (stopped()) return;
      if (token == null) {
        _status(SyncState.local, last);
        return;
      }
      _status(SyncState.active, last);
      await _checkProtocol();
      if (stopped()) return;
      var cursor = await store.setting('sync_cursor') ?? '0';
      var conflict = (await conflicts()).isNotEmpty;
      if (!conflict) {
        for (var batch = 0; batch < 50 && !stopped(); batch++) {
          final pending = await store.pending();
          if (pending.isEmpty) break;
          final response = await _request(
            'POST',
            '/v1/sync/push',
            token: token,
            body: {'mutations': pending},
          );
          if (stopped()) return;
          final acks = (response['results'] as List).cast<DataRowMap>();
          if (acks.isEmpty ||
              acks.length > pending.length ||
              acks.any(
                (result) =>
                    ![
                      'accepted',
                      'conflict',
                      'invalid',
                    ].contains(result['status']) ||
                    (result['status'] == 'accepted' &&
                        (result['cursor'] is! String ||
                            !RegExp(r'^[1-9][0-9]{0,18}$')
                                .hasMatch(result['cursor'] as String))),
              )) {
            throw const FormatException('API trả lời đồng bộ không đầy đủ.');
          }
          await store.receiveAcks(pending, acks);
          conflict = acks.any((result) => result['status'] != 'accepted');
          if (conflict) break;
          if (acks.length != pending.length) {
            throw const FormatException('Thiếu kết quả ghi.');
          }
        }
      }
      var hasMore = true;
      while (hasMore && !stopped()) {
        final response = await _request(
          'GET',
          '/v1/sync/pull',
          token: token,
          query: {'cursor': cursor, 'limit': '100'},
        );
        if (stopped()) return;
        final events = (response['events'] as List).cast<DataRowMap>();
        final next = response['cursor'] as String;
        var expected = BigInt.parse(cursor);
        for (final record in events) {
          expected += BigInt.one;
          if (BigInt.parse(record['cursor'] as String) != expected) {
            throw const FormatException('Thiếu sự kiện đồng bộ.');
          }
        }
        hasMore = response['hasMore'] == true;
        if (next != expected.toString() || (hasMore && events.isEmpty)) {
          throw const FormatException('Cursor không hợp lệ.');
        }
        if (events.isNotEmpty || !hasMore) {
          await store.receiveEvents(events, next, finalPage: !hasMore);
        }
        cursor = next;
      }
      if (stopped()) return;
      conflict = (await conflicts()).isNotEmpty;
      if (conflict) {
        _status(SyncState.conflict, last);
        return;
      }
      if ((await store.rows('SELECT sequence FROM outbox LIMIT 1'))
          .isNotEmpty) {
        retry = Timer(const Duration(seconds: 1), () => unawaited(sync()));
        return;
      }
      failures = 0;
      last = DateTime.now().toUtc().toIso8601String();
      await store.writeSetting('sync_last', last);
      _status(SyncState.done, last);
    } on SyncFailure catch (e) {
      if (stopped()) return;
      if (e.status == 401) {
        _status(SyncState.expired, last);
      } else {
        _retry(last, SyncState.failed, limited: e.status == 429);
      }
    } on TimeoutException {
      if (!stopped()) _retry(last, SyncState.offline);
    } on http.ClientException {
      if (!stopped()) _retry(last, SyncState.offline);
    } catch (_) {
      if (!stopped()) _retry(last, SyncState.failed);
    } finally {
      running = false;
    }
  }

  void _retry(String? last, SyncState state, {bool limited = false}) {
    if (disposed || signingOut) return;
    _status(state, last);
    failures++;
    final seconds = limited ? 60 : min(90, 2 * (1 << min(5, failures)));
    retry = Timer(
      Duration(seconds: seconds, milliseconds: Random().nextInt(900)),
      () => unawaited(sync()),
    );
  }

  Future<List<DataRowMap>> conflicts() =>
      store.rows('SELECT * FROM conflicts WHERE resolution IS NULL');

  Future<List<DataRowMap>> devices() async {
    final token = await _linkedToken();
    if (token == null) return [];
    return ((await _request('GET', '/v1/devices', token: token))['devices']
            as List)
        .cast<DataRowMap>();
  }

  Future<void> revoke(String target) async {
    final token = await _linkedToken();
    if (token == null) return;
    if (target == await secureStorage.read(key: 'cloud_device')) {
      await signOut();
      return;
    }
    await _request('DELETE', '/v1/devices/$target', token: token);
  }

  Future<void> signOut() async {
    if (await store.pendingCount() > 0 || (await conflicts()).isNotEmpty) {
      throw StateError(
        'Còn dữ liệu chưa đồng bộ. Hãy đồng bộ trước khi đăng xuất.',
      );
    }
    signingOut = true;
    _sessionGeneration++;
    retry?.cancel();
    try {
      final token = await _linkedToken();
      final device = await secureStorage.read(key: 'cloud_device');
      await secureStorage.delete(key: 'cloud_session');
      await secureStorage.delete(key: 'cloud_email');
      await secureStorage.delete(key: 'cloud_endpoint');
      _status(SyncState.local, await store.setting('sync_last'));
      if (token != null && device != null) {
        try {
          await _request('DELETE', '/v1/devices/$device', token: token);
        } on SyncFailure catch (error) {
          if (error.status != 401) rethrow;
        }
      }
    } finally {
      signingOut = false;
    }
  }

  void dispose() {
    disposed = true;
    retry?.cancel();
    client.close();
    status.dispose();
  }
}

String syncLabel(SyncState state) => switch (state) {
  SyncState.local => 'Chỉ trên thiết bị',
  SyncState.active => 'Đang đồng bộ',
  SyncState.done => 'Đã đồng bộ',
  SyncState.offline => 'Chờ kết nối',
  SyncState.failed => 'Đồng bộ thất bại',
  SyncState.expired => 'Phiên hết hạn · hãy liên kết lại',
  SyncState.conflict => 'Cần xử lý xung đột',
};

class CloudPanel extends ConsumerStatefulWidget {
  const CloudPanel({super.key});
  @override
  ConsumerState<CloudPanel> createState() => _CloudPanelState();
}

class _CloudPanelState extends ConsumerState<CloudPanel> {
  bool busy = false, requested = false;
  String email = '', otp = '', error = '';

  Future<void> action(Future<void> Function() run) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await run();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = switch (e) {
            StateError() => e.message,
            SyncFailure(status: 401) =>
              'Mã xác nhận không hợp lệ hoặc đã hết hạn.',
            SyncFailure(status: 429) =>
              'Bạn đã thử nhiều lần. Hãy thử lại sau.',
            _ => 'Không thể thực hiện. Hãy kiểm tra kết nối và thử lại.',
          },
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(syncProvider);
    ref.watch(refreshProvider);
    return ValueListenableBuilder(
      valueListenable: service.status,
      builder: (context, sync, child) => Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              syncLabel(sync.state),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (sync.last != null)
              Text(
                'Đồng bộ gần nhất · ${businessDate(DateTime.parse(sync.last!))} ${DateTime.parse(sync.last!).toUtc().add(vietnamOffset).toIso8601String().substring(11, 16)}',
              ),
            FutureBuilder(
              future: service.store.pendingCount(),
              builder: (context, snap) => snap.hasData && (snap.data ?? 0) > 0
                  ? Text('Thay đổi đang chờ: ${snap.data}')
                  : const SizedBox.shrink(),
            ),
            if (sync.state == SyncState.offline ||
                sync.state == SyncState.failed)
              const Text('Dữ liệu đã lưu trên thiết bị. Bạn có thể thử lại.'),
            FutureBuilder(
              future: service.linkedEmail(),
              builder: (context, snap) {
                final signedIn = snap.data;
                if (signedIn != null && sync.state != SyncState.expired) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(signedIn),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: busy
                                ? null
                                : () => action(() => service.sync(force: true)),
                            child: const Text('Đồng bộ ngay'),
                          ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () =>
                                      action(() => _devices(context, service)),
                            child: const Text('Thiết bị'),
                          ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => action(service.signOut),
                            child: const Text('Đăng xuất'),
                          ),
                        ],
                      ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 9),
                    const Text(
                      'Liên kết tài khoản để tải dữ liệu trên thiết bị lên và khôi phục sổ trên máy mới.',
                    ),
                    if (signedIn != null)
                      TextButton(
                        onPressed: busy ? null : () => action(service.signOut),
                        child: const Text('Đăng xuất'),
                      ),
                    PaddedField(
                      label: 'Email',
                      initial: signedIn ?? email,
                      onChanged: (v) => email = v.trim(),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => action(() async {
                              if (email.isEmpty) email = signedIn ?? '';
                              if (!email.contains('@')) {
                                throw StateError('Nhập địa chỉ email.');
                              }
                              await service.requestCode(email);
                              if (mounted) setState(() => requested = true);
                            }),
                      child: Text(
                        requested ? 'Gửi lại mã' : 'Gửi mã qua email',
                      ),
                    ),
                    if (requested) ...[
                      PaddedField(
                        label: 'Mã xác nhận (6 số)',
                        numeric: true,
                        onChanged: (v) => otp = v,
                      ),
                      FilledButton(
                        onPressed: busy
                            ? null
                            : () => action(() async {
                                await service.link(
                                  email,
                                  otp,
                                  'MoneyFlow Android',
                                );
                                if (mounted) setState(() => requested = false);
                              }),
                        child: const Text('Liên kết và đồng bộ'),
                      ),
                    ],
                  ],
                );
              },
            ),
            if (sync.state == SyncState.conflict)
              TextButton(
                onPressed: busy
                    ? null
                    : () => action(() => _conflicts(context, service)),
                child: const Text('Xem xung đột'),
              ),
            if (error.isNotEmpty)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _devices(BuildContext context, SyncService service) async {
    final devices = await service.devices();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Thiết bị đã liên kết'),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final device in devices)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(rowName(device)),
                    subtitle: Text(
                      device['revoked_at'] == null
                          ? 'Phiên đã cấp'
                          : 'Đã thu hồi',
                    ),
                    trailing: device['revoked_at'] == null
                        ? TextButton(
                            onPressed: () async {
                              Navigator.pop(dialog);
                              await action(() => service.revoke(rowId(device)));
                              if (mounted) setState(() {});
                            },
                            child: const Text('Thu hồi'),
                          )
                        : null,
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  Future<void> _conflicts(BuildContext context, SyncService service) async {
    final conflicts = await service.conflicts();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Xung đột đồng bộ'),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final conflict in conflicts)
                  _ConflictTile(
                    service: service,
                    conflict: conflict,
                    onResolved: () {
                      if (dialog.mounted) Navigator.pop(dialog);
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }
}

class _ConflictTile extends StatefulWidget {
  const _ConflictTile({
    required this.service,
    required this.conflict,
    required this.onResolved,
  });
  final SyncService service;
  final DataRowMap conflict;
  final VoidCallback onResolved;
  @override
  State<_ConflictTile> createState() => _ConflictTileState();
}

class _ConflictTileState extends State<_ConflictTile> {
  bool busy = false;
  String? error;
  @override
  Widget build(BuildContext context) {
    final local = jsonDecode(widget.conflict['local'] as String) as DataRowMap;
    final remote =
        jsonDecode(widget.conflict['remote'] as String) as DataRowMap;
    final localData = local['data'] as DataRowMap;
    final desired = localData['replacement'] as DataRowMap?;
    final current = remote['current'] as DataRowMap?;
    final description = (desired ?? localData);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Bản trên thiết bị · ${description['note'] ?? description['name'] ?? local['entity']}',
        ),
        if (description['amount'] is int)
          AmountText(description['amount'] as int),
        Text(
          'Bản cloud · ${current?['note'] ?? current?['name'] ?? 'Phiên bản mới hơn'}',
        ),
        if (current?['amount'] is int) AmountText(current!['amount'] as int),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: busy ? null : () => _resolve(local, false),
              child: const Text('Dùng bản cloud'),
            ),
            if (local['entity'] == 'revision' && desired != null)
              TextButton(
                onPressed: busy ? null : () => _resolve(local, true),
                child: const Text('Áp dụng lại bản sửa'),
              ),
          ],
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  Future<void> _resolve(DataRowMap mutation, bool reapply) async {
    setState(() => busy = true);
    try {
      if (reapply) {
        await widget.service.store.reapplyRevision(mutation);
      } else {
        await widget.service.store.resolveRemote(mutation['id'] as String);
      }
      await widget.service.sync(force: true);
      widget.onResolved();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Không thể áp dụng lựa chọn này. Bản sửa được giữ lại.';
        });
      }
    }
  }
}
