import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:local_auth/local_auth.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

import 'backup.dart';
import 'cloud.dart';
import 'dashboard_layout.dart';
import 'debt.dart';
import 'finance.dart';
import 'main.dart';
import 'planning.dart';
import 'store.dart';

List<int> secureBytes(int length) {
  final random = Random.secure();
  return List<int>.generate(length, (_) => random.nextInt(256));
}

Future<SecretKey> deriveKey(String passphrase, List<int> salt) => Pbkdf2(
  macAlgorithm: Hmac.sha256(),
  iterations: 600000,
  bits: 256,
).deriveKey(secretKey: SecretKey(utf8.encode(passphrase)), nonce: salt);

bool _constantTime(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var xor = 0;
  for (var i = 0; i < a.length; i++) {
    xor |= a[i] ^ b[i];
  }
  return xor == 0;
}

class PinStore {
  static const key = 'app_pin_v1';
  Future<bool> configured() async => await secureStorage.read(key: key) != null;

  Future<void> save(String pin) async {
    final salt = secureBytes(16);
    final derived = await deriveKey(pin, salt);
    await secureStorage.write(
      key: key,
      value:
          '${base64Encode(salt)}.${base64Encode(await derived.extractBytes())}',
    );
    await secureStorage.delete(key: 'pin_failures');
  }

  Future<bool> verify(String candidate) async {
    final pin = (await secureStorage.read(key: key))?.split('.');
    if (pin == null) return false;
    final failure = (await secureStorage.read(key: 'pin_failures'))?.split(':');
    final attempts = int.tryParse(failure?.firstOrNull ?? '') ?? 0;
    final until = int.tryParse(failure?.lastOrNull ?? '') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (until > now) {
      throw StateError('Thử lại sau ${((until - now) / 1000).ceil()} giây.');
    }
    final derived = await deriveKey(candidate, base64Decode(pin[0]));
    final valid = _constantTime(
      await derived.extractBytes(),
      base64Decode(pin[1]),
    );
    if (valid) {
      await secureStorage.delete(key: 'pin_failures');
    } else {
      final seconds = attempts < 4
          ? 0
          : min(300, 5 * (1 << min(6, attempts - 4)));
      await secureStorage.write(
        key: 'pin_failures',
        value: '${attempts + 1}:${now + seconds * 1000}',
      );
    }
    return valid;
  }
}

class DeviceGate extends ConsumerStatefulWidget {
  const DeviceGate({
    super.key,
    required this.child,
    required this.onQuickEntry,
  });
  final Widget child;
  final ValueChanged<Operation> onQuickEntry;
  @override
  ConsumerState<DeviceGate> createState() => _DeviceGateState();
}

class _DeviceGateState extends ConsumerState<DeviceGate>
    with WidgetsBindingObserver {
  final controller = TextEditingController();
  late final MoneyStore store = ref.read(storeProvider);
  final auth = LocalAuthentication();
  final pin = PinStore();
  bool ready = false,
      enabled = false,
      locked = false,
      biometric = false,
      busy = false;
  bool lifecycleBiometric = false, refreshing = false;
  bool background = false;
  DateTime? pausedAt;
  Timer? idle, refresh, cloudPoll;
  StreamSubscription<void>? databaseSubscription;
  StreamSubscription<Uri?>? launcherSubscription;
  Operation? queuedOperation;
  String error = '';
  Duration timeout = const Duration(minutes: 5);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(load());
  }

  Future<void> load() async {
    try {
      final configured = await pin.configured();
      final mode = ThemeMode.values
          .where((mode) => mode.name == ref.read(themeProvider).name)
          .first;
      final storedMode = await store.setting('theme');
      final enableBiometric = await store.setting('biometric') == 'yes';
      final minutes =
          int.tryParse(await store.setting('lock_minutes') ?? '') ?? 5;
      if (!mounted) return;
      ref
          .read(themeProvider.notifier)
          .select(
            ThemeMode.values
                    .where((theme) => theme.name == storedMode)
                    .firstOrNull ??
                mode,
          );
      setState(() {
        ready = true;
        enabled = configured;
        locked = configured;
        biometric = enableBiometric;
        timeout = Duration(minutes: minutes);
      });
      databaseSubscription = store.changes.stream.listen(
        (_) => scheduleRefresh(),
      );
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          launcherSubscription = HomeWidget.widgetClicked.listen(
            handleLauncher,
            onError: (Object _) {},
          );
          handleLauncher(await HomeWidget.initiallyLaunchedFromHomeWidget());
        } catch (_) {
          // The widget launcher is optional. The local ledger is already open.
        }
      }
      if (cloudConfigured) {
        cloudPoll = Timer.periodic(const Duration(seconds: 45), (_) {
          if (!locked && !background && mounted) {
            unawaited(ref.read(syncProvider).sync());
          }
        });
      }
      if (!configured) scheduleRefresh();
    } catch (_) {
      if (mounted) {
        setState(() {
          ready = true;
          error = 'Không thể mở dữ liệu trên thiết bị.';
        });
      }
    }
  }

  void handleLauncher(Uri? uri) {
    final operation = switch (uri?.queryParameters['type']) {
      'income' => Operation.income,
      'expense' => Operation.expense,
      _ => null,
    };
    if (operation == null || !mounted) return;
    if (!ready || locked) {
      queuedOperation = operation;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onQuickEntry(operation);
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !lifecycleBiometric) {
      background = true;
      pausedAt = DateTime.now();
    }
    if (state == AppLifecycleState.resumed) {
      background = false;
      final time = pausedAt;
      if (enabled &&
          time != null &&
          DateTime.now().difference(time) >= timeout) {
        lock();
      }
      pausedAt = null;
      if (!locked && !lifecycleBiometric) scheduleRefresh();
    }
  }

  void lock() {
    if (!mounted || !enabled || locked || lifecycleBiometric) return;
    idle?.cancel();
    controller.clear();
    setState(() {
      locked = true;
      busy = false;
      error = '';
    });
  }

  void resetIdle() {
    if (!enabled || locked) return;
    idle?.cancel();
    idle = Timer(timeout, lock);
  }

  void scheduleRefresh() {
    if (locked || background) return;
    refresh?.cancel();
    refresh = Timer(
      const Duration(milliseconds: 550),
      () => unawaited(refreshDevice()),
    );
  }

  Future<void> refreshDevice() async {
    if (refreshing || locked || !mounted) return;
    refreshing = true;
    try {
      await generateDue(store, through: today);
    } catch (_) {
      // A schedule with invalid references can be corrected in the calendar.
    }
    try {
      await updateDeviceSurfaces(store);
    } catch (_) {
      // Widget and notification facilities are optional on this device.
    }
    try {
      if (!mounted) return;
      if (cloudConfigured) unawaited(ref.read(syncProvider).sync());
      final configured = await pin.configured();
      final enableBiometric = await store.setting('biometric') == 'yes';
      final minutes =
          int.tryParse(await store.setting('lock_minutes') ?? '') ?? 5;
      if (!mounted) return;
      enabled = configured;
      biometric = enableBiometric;
      timeout = Duration(minutes: minutes);
      if (idle == null || !idle!.isActive) resetIdle();
    } finally {
      refreshing = false;
    }
  }

  void unlock() {
    if (!mounted) return;
    controller.clear();
    setState(() {
      locked = false;
      busy = false;
      error = '';
    });
    resetIdle();
    scheduleRefresh();
    final queued = queuedOperation;
    queuedOperation = null;
    if (queued != null) {
      handleLauncher(Uri(queryParameters: {'type': queued.name}));
    }
  }

  Future<void> unlockPin() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      if (await pin.verify(controller.text)) {
        unlock();
        return;
      }
      if (mounted) {
        setState(() {
          busy = false;
          error = 'PIN chưa đúng.';
        });
      }
    } on StateError catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Không thể xác minh PIN.';
        });
      }
    }
  }

  Future<void> unlockBiometric() async {
    if (busy) return;
    setState(() {
      busy = true;
      lifecycleBiometric = true;
    });
    try {
      if (await auth.authenticate(
        localizedReason: 'Mở khóa MoneyFlow',
        biometricOnly: true,
      )) {
        unlock();
        return;
      }
    } on LocalAuthException {
      if (mounted) setState(() => error = 'Hãy mở khóa bằng PIN.');
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          lifecycleBiometric = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    idle?.cancel();
    refresh?.cancel();
    cloudPoll?.cancel();
    unawaited(databaseSubscription?.cancel());
    unawaited(launcherSubscription?.cancel());
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (error.isNotEmpty && !locked) {
      return Scaffold(body: Center(child: Text(error)));
    }
    return Stack(
      children: [
        ExcludeSemantics(
          excluding: locked,
          child: Offstage(
            offstage: locked,
            child: TickerMode(
              enabled: !locked,
              child: Listener(
                onPointerDown: (_) => resetIdle(),
                child: widget.child,
              ),
            ),
          ),
        ),
        if (locked)
          Scaffold(
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.lock_outline, color: green, size: 42),
                        const SizedBox(height: 17),
                        Text(
                          'Mở khóa MoneyFlow',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 17),
                        TextField(
                          controller: controller,
                          obscureText: true,
                          keyboardType: TextInputType.number,
                          maxLength: 12,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: InputDecoration(
                            labelText: 'PIN',
                            errorText: error.isEmpty ? null : error,
                          ),
                          onSubmitted: (_) => unlockPin(),
                        ),
                        FilledButton(
                          onPressed: busy ? null : unlockPin,
                          child: const Text('Mở khóa'),
                        ),
                        if (biometric)
                          TextButton.icon(
                            onPressed: busy ? null : unlockBiometric,
                            icon: const Icon(Icons.fingerprint),
                            label: const Text('Dùng sinh trắc học'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

final _notifications = FlutterLocalNotificationsPlugin();
bool _initialized = false;
Future<void> _initializeNotifications() async {
  if (_initialized) return;
  zones.initializeTimeZones();
  await _notifications.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestSoundPermission: false,
        requestBadgePermission: false,
      ),
    ),
  );
  _initialized = true;
}

Future<bool> requestNotificationPermission() async {
  await _initializeNotifications();
  final android = _notifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  if (android != null) {
    return await android.requestNotificationsPermission() ?? false;
  }
  final ios = _notifications
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();
  return await ios?.requestPermissions(
        alert: true,
        badge: false,
        sound: true,
      ) ??
      false;
}

Future<void> updateDeviceSurfaces(MoneyStore store) async {
  final rules = await store.items('recurring');
  final accounts = {
    for (final account in await store.accounts()) rowId(account): account,
  };
  final allDetails = await store.items('account_details');
  final details = outstandingDueDetails(accounts.values.toList(), allDetails);
  if (defaultTargetPlatform == TargetPlatform.android) {
    final hide = await store.setting('widget_show') != 'yes';
    final summary = hide ? null : FinancialSummary(await store.totals());
    final now = today.substring(0, 7);
    final period = hide
        ? null
        : FinancialSummary(
            await store.totals(from: monthStart(now), until: nextMonth(now)),
          );
    final due =
        details
            .where((row) => (row['due'] as String? ?? '').compareTo(today) >= 0)
            .map((row) => row['due'] as String)
            .toList()
          ..sort();
    final values = {
      'balance': hide ? null : money(summary!.money),
      'flow': hide
          ? null
          : 'Thu ${money(period!.income)} · Chi ${money(period.expense)}',
      'due': hide || due.isEmpty ? null : 'Đến hạn ${due.first}',
    };
    for (final entry in values.entries) {
      await HomeWidget.saveWidgetData<String>(entry.key, entry.value);
    }
    await HomeWidget.updateWidget(androidName: 'MoneyFlowWidget');
  }
  if (await store.setting('notifications') != 'yes') {
    if (_initialized) await _notifications.cancelAllPendingNotifications();
    return;
  }
  await _initializeNotifications();
  final private = await store.setting('notify_show') != 'yes';
  final hcm = tz.getLocation('Asia/Ho_Chi_Minh');
  final now = tz.TZDateTime.now(hcm);
  final scheduled = <int>{};
  final pending = await _notifications.pendingNotificationRequests();
  final records =
      <
        ({DataRowMap row, String due, String target, bool overdue, bool isDebt})
      >[
        for (final rule in rules.where((r) => r['enabled'] != false))
          for (final date in occurrenceDates(
            rule,
            today,
            shiftDate(today, 60),
          ).take(12))
            (
              row: rule,
              due: date,
              target: shiftDate(date, -(rule['notice_days'] as int? ?? 1)),
              overdue: false,
              isDebt: false,
            ),
      ];
  for (final detail in allDetails) {
    final account = accounts[rowId(detail)];
    if (account == null || !kind(account).isDebt || account['archived'] == 1) {
      continue;
    }
    final periods = await store.debtPeriods(
      rowId(detail),
      today,
      details: detail,
    );
    final reminders = loanReminders(
      periods: periods
          .where((period) => period.due.compareTo(shiftDate(today, 61)) <= 0)
          .toList(),
      maturity: detail['due'] as String? ?? '',
      today: today,
      interestDays:
          (detail['interest_notices'] as List?)?.cast<int>() ?? [1, 3, 7],
      maturityDays:
          (detail['maturity_notices'] as List?)?.cast<int>() ?? [7, 15, 30],
    );
    for (final reminder in reminders) {
      records.add((
        row: detail,
        due: reminder.due,
        target: reminder.target,
        overdue: reminder.overdue,
        isDebt: true,
      ));
    }
  }
  records.sort((a, b) => a.target.compareTo(b.target));
  const genericDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'finance_reminders',
      'Nhắc lịch tài chính',
      visibility: NotificationVisibility.private,
    ),
    iOS: DarwinNotificationDetails(),
  );
  for (final record in records) {
    final target = loanDay(record.target);
    final at = tz.TZDateTime(hcm, target.year, target.month, target.day, 9);
    final fingerprint = ids.v5(
      rowId(record.row),
      '${record.due}|${record.target}|${record.overdue}|${record.isDebt || private}',
    );
    final id = int.parse(fingerprint.substring(0, 7), radix: 16);
    final body = record.overdue
        ? 'Bạn có một khoản đã quá hạn.'
        : record.isDebt || private
        ? 'Bạn có một khoản sắp đến hạn.'
        : '${rowName(record.row)} · ${record.due}';
    if (!at.isAfter(now)) {
      if (record.isDebt &&
          record.overdue &&
          !pending.any((item) => item.id == id) &&
          await store.setting('debt_notice_$id') != 'sent') {
        // Schedulers can deliver past alarms after a device powers on. Use the same ID.
        await _notifications.show(
          id: id,
          title: 'Nhắc lịch MoneyFlow',
          body: body,
          notificationDetails: genericDetails,
        );
        await store.write('INSERT OR IGNORE INTO settings VALUES (?,?)', [
          'debt_notice_$id',
          'sent',
        ]);
      } else if (record.overdue && pending.any((item) => item.id == id)) {
        scheduled.add(id);
      }
      continue;
    }
    if (scheduled.length >= 50 || !scheduled.add(id)) continue;
    if (pending.any((item) => item.id == id)) continue;
    await _notifications.zonedSchedule(
      id: id,
      title: 'Nhắc lịch MoneyFlow',
      body: body,
      scheduledDate: at,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      notificationDetails: genericDetails,
    );
    if (record.overdue) {
      await store.write('INSERT OR IGNORE INTO settings VALUES (?,?)', [
        'debt_notice_$id',
        'sent',
      ]);
    }
  }
  for (final item in pending.where((item) => !scheduled.contains(item.id))) {
    await _notifications.cancel(id: item.id);
  }
}

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    ref.watch(refreshProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Cài đặt')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        children: [
          const SectionLabel('Sổ tài chính'),
          Panel(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.add),
              title: const Text('Tạo sổ'),
              onTap: () => createBook(context, ref),
            ),
          ),
          const SectionLabel('Giao diện'),
          SelectField<ThemeMode>(
            label: 'Chế độ hiển thị',
            value: ref.watch(themeProvider),
            options: const [
              (ThemeMode.system, 'Theo hệ thống'),
              (ThemeMode.light, 'Sáng'),
              (ThemeMode.dark, 'Tối'),
            ],
            onChanged: (mode) {
              if (mode == null) return;
              ref.read(themeProvider.notifier).select(mode);
              unawaited(store.setSetting('theme', mode.name));
            },
          ),
          Panel(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.space_dashboard_outlined),
              title: const Text('Tùy chỉnh tổng quan'),
              onTap: () => configureDashboard(context, ref),
            ),
          ),
          const SectionLabel('Bảo mật thiết bị'),
          Panel(
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Thiết lập hoặc đổi PIN'),
                  leading: const Icon(Icons.lock_outline),
                  onTap: () => _configurePin(context, store),
                ),
                _ToggleSetting(
                  store: store,
                  label: 'Mở khóa bằng sinh trắc học',
                  keyName: 'biometric',
                  beforeEnable: () async =>
                      await PinStore().configured() &&
                      await LocalAuthentication().getAvailableBiometrics().then(
                        (items) => items.isNotEmpty,
                      ),
                ),
                FutureBuilder(
                  future: store.setting('lock_minutes'),
                  builder: (context, snap) => SelectField<String>(
                    label: 'Khóa sau khi không sử dụng',
                    value: snap.data ?? '5',
                    options: const [
                      ('1', '1 phút'),
                      ('5', '5 phút'),
                      ('15', '15 phút'),
                      ('30', '30 phút'),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        unawaited(store.setSetting('lock_minutes', v));
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          const SectionLabel('Thông báo và widget'),
          Panel(
            child: Column(
              children: [
                _ToggleSetting(
                  store: store,
                  label: 'Nhắc trước hạn',
                  keyName: 'notifications',
                  beforeEnable: () async {
                    final allowed = await requestNotificationPermission();
                    if (!allowed && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Chưa có quyền thông báo. Cho phép trong cài đặt thiết bị để nhận nhắc lịch.',
                          ),
                        ),
                      );
                    }
                    return allowed;
                  },
                ),
                _ToggleSetting(
                  store: store,
                  label: 'Hiện chi tiết trong thông báo',
                  keyName: 'notify_show',
                ),
                _ToggleSetting(
                  store: store,
                  label: 'Hiện số tiền trên widget Android',
                  keyName: 'widget_show',
                ),
              ],
            ),
          ),
          if (cloudConfigured) ...[
            const SectionLabel('Đồng bộ dữ liệu'),
            const CloudPanel(),
          ],
          const SectionLabel('Sao lưu và nhập xuất'),
          const BackupPanel(),
        ],
      ),
    );
  }
}

class _ToggleSetting extends StatelessWidget {
  const _ToggleSetting({
    required this.store,
    required this.label,
    required this.keyName,
    this.beforeEnable,
  });
  final MoneyStore store;
  final String label, keyName;
  final Future<bool> Function()? beforeEnable;
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: store.setting(keyName),
    builder: (context, snap) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      value: snap.data == 'yes',
      onChanged: (value) async {
        if (!value || beforeEnable == null || await beforeEnable!()) {
          await store.setSetting(keyName, value ? 'yes' : 'no');
        } else if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Hãy thiết lập PIN và sinh trắc học trên thiết bị.',
              ),
            ),
          );
        }
      },
    ),
  );
}

Future<void> _configurePin(BuildContext context, MoneyStore store) async {
  final pin = PinStore();
  final existing = await pin.configured();
  if (!context.mounted) return;
  var current = '', next = '', repeat = '', error = '';
  var busy = false;
  await showDialog<void>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, set) => AlertDialog(
        title: const Text('PIN MoneyFlow'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (label, callback) in <(String, ValueChanged<String>)>[
                if (existing) ('PIN hiện tại', (v) => current = v),
                ('PIN mới (6–12 chữ số)', (v) => next = v),
                ('Nhập lại PIN mới', (v) => repeat = v),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    maxLength: 12,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: label,
                      counterText: '',
                    ),
                    onChanged: callback,
                  ),
                ),
              if (error.isNotEmpty)
                Text(error, style: const TextStyle(color: red)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(dialog),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if (next.length < 6 || next != repeat) {
                      set(
                        () => error = 'PIN mới phải có ít nhất 6 chữ số và khớp xác nhận.',
                      );
                      return;
                    }
                    set(() => busy = true);
                    try {
                      if (existing && !await pin.verify(current)) {
                        if (dialog.mounted) {
                          set(() {
                            error = 'PIN hiện tại chưa đúng.';
                            busy = false;
                          });
                        }
                        return;
                      }
                      await pin.save(next);
                      await store.setSetting('pin_enabled', 'yes');
                      if (dialog.mounted) Navigator.pop(dialog);
                    } catch (e) {
                      if (dialog.mounted) {
                        set(() {
                          error = e is StateError
                              ? e.message
                              : 'Không thể lưu PIN.';
                          busy = false;
                        });
                      }
                    }
                  },
            child: const Text('Lưu'),
          ),
        ],
      ),
    ),
  );
}
