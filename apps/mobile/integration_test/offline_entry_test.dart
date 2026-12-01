import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyflow/debt.dart';
import 'package:moneyflow/device.dart';
import 'package:moneyflow/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('posts an expense and corrects debt opening in airplane mode', (
    tester,
  ) async {
    await app.main();
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    final create = find.text('Tạo sổ tài chính').hitTestable();
    await waitFor(tester, create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Sổ kiểm thử');
    await tester.tap(find.text('Lưu').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Nguồn tiền').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Thêm nguồn tiền').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Tên'),
      'Tiền mặt',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Số dư đầu kỳ (₫)'),
      '5000000',
    );
    await tester.tap(find.text('Lưu').last);
    await tester.pumpAndSettle();
    await waitFor(tester, find.text('5.000.000 ₫'));

    await tester.tap(find.text('Ghi chép').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Số tiền'), '500000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await waitFor(tester, find.text('4.500.000 ₫'));

    await tester.tap(find.text('Công nợ').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Thêm công nợ').hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Tên công nợ'),
      'Vay kiểm thử',
    );
    final opening = find.descendant(
      of: find.byKey(const ValueKey('debt-opening')),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(opening, '180000');
    expect(find.text('180.000'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('debt-save')).hitTestable());
    await tester.pumpAndSettle();
    await waitFor(tester, find.text('180.000 ₫'));

    await tester.tap(find.text('Chỉnh sửa').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('180.000'), findsOneWidget);
    await tester.enterText(opening, '1800000');
    await tester.tap(find.byKey(const ValueKey('debt-save')).hitTestable());
    await tester.pumpAndSettle();
    await waitFor(tester, find.text('1.800.000 ₫'));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await waitFor(tester, find.text('1.800.000 ₫'));

    final scope = ProviderScope.containerOf(
      tester.element(find.byType(app.MoneyFlow)),
    );
    final store = scope.read(app.storeProvider);
    final accounts = await store.accounts();
    final debt = accounts.singleWhere(
      (account) => app.rowName(account) == 'Vay kiểm thử',
    );
    final cash = accounts.singleWhere(
      (account) => app.rowName(account) == 'Tiền mặt',
    );
    final id = app.rowId(debt);
    final detail = await store.debtDetails(id);
    final book = debt['book_id'] as String;
    final firstDay = loanDay(app.today);
    Future<void> setMaturity(int days) async {
      await store.saveItem('account_details', book, {
        ...detail,
        'due': loanDate(firstDay.add(Duration(days: days))),
      }, id: id);
      await updateDeviceSurfaces(store);
    }

    await store.setSetting('notifications', 'yes');
    final plugin = FlutterLocalNotificationsPlugin();
    Future<Set<int>> pending() async =>
        (await plugin.pendingNotificationRequests())
            .map((request) => request.id)
            .toSet();
    await setMaturity(40);
    final first = await pending();
    expect(first, hasLength(4));
    await updateDeviceSurfaces(store);
    expect(await pending(), first);
    await setMaturity(41);
    final revised = await pending();
    expect(revised, hasLength(4));
    expect(revised.intersection(first), isEmpty);

    final due = (await store.debtDetails(id))['due'] as String;
    await store.recordDebtPayment(
      debt: id,
      funding: app.rowId(cash),
      principal: 1800000,
      interest: 0,
      date: app.today,
      due: due,
    );
    await updateDeviceSurfaces(store);
    expect(await pending(), isEmpty);
  });
}

Future<void> waitFor(WidgetTester tester, Finder finder) async {
  for (var frame = 0; frame < 80; frame++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(const Duration(milliseconds: 100));
  }
  final visibleText = tester
      .widgetList<Text>(find.byType(Text))
      .map((widget) => widget.data)
      .whereType<String>()
      .join(' | ');
  expect(finder, findsWidgets, reason: 'Visible text: $visibleText');
}
