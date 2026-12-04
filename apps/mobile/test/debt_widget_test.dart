import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyflow/debt.dart';
import 'package:moneyflow/debt_page.dart';
import 'package:moneyflow/finance.dart';
import 'package:moneyflow/main.dart';
import 'package:moneyflow/store.dart';

void main() {
  testWidgets(
    'debt edit at 320dp and large text keeps Save above keyboard and refreshes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.35;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final store = MoneyStore.memory();
      addTearDown(store.close);
      await tester.runAsync(() async {
        await store.addBook('Sổ chính');
        final book = rowId((await store.books()).single);
        await store.addAccount(
          book,
          'Vay chính',
          AccountKind.payable,
          initial: 180000,
        );
        await store.addBook('Sổ phụ');
        final second = rowId((await store.books()).last);
        await store.addAccount(
          second,
          'Vay phụ',
          AccountKind.payable,
          initial: 50000,
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [storeProvider.overrideWithValue(store)],
          child: const MoneyFlow(deviceSecurity: false),
        ),
      );
      Future<void> settle() async {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pumpAndSettle();
      }

      await settle();
      await tester.tap(find.text('Công nợ').last);
      await settle();
      expect(find.text('230.000 ₫'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Vay phụ'),
        120,
        scrollable: find
            .descendant(
              of: find.byType(DebtsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Vay phụ').hitTestable(), findsOneWidget);
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(DebtsPage)),
      );
      final books = (await tester.runAsync(store.books))!;
      scope.read(activeBookProvider.notifier).select(rowId(books.first));
      await settle();
      expect(find.text('Vay phụ'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Vay chính'),
        -120,
        scrollable: find
            .descendant(
              of: find.byType(DebtsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('Vay chính').hitTestable());
      await settle();
      expect(
        find.text('Dư nợ hiện tại'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((widget) => widget.data)
            .whereType<String>()
            .join(' | '),
      );

      final edit = find.text('Chỉnh sửa').hitTestable();
      await tester.scrollUntilVisible(
        edit,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(edit);
      await settle();
      expect(find.text('180.000'), findsOneWidget);
      final amount = find.descendant(
        of: find.byKey(const ValueKey('debt-opening')),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(amount, '1800000');
      tester.view.viewInsets = const FakeViewPadding(bottom: 285);
      await settle();
      expect(find.text('1.800.000'), findsOneWidget);
      final save = find.byKey(const ValueKey('debt-save'));
      expect(save.hitTestable(), findsOneWidget);
      expect(tester.getRect(save).bottom, lessThanOrEqualTo(355));
      expect(tester.takeException(), isNull);
      await tester.tap(save);
      tester.view.resetViewInsets();
      await settle();
      expect(
        find.text('Dư nợ hiện tại'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((widget) => widget.data)
            .whereType<String>()
            .join(' | '),
      );
      expect(find.text('1.800.000 ₫'), findsWidgets);
      scope.read(privacyProvider.notifier).toggle();
      await settle();
      expect(find.text('1.800.000 ₫'), findsNothing);
      expect(find.text('••••••'), findsWidgets);
      scope.read(themeProvider.notifier).select(ThemeMode.dark);
      await settle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'new loan form uses a date picker and reveals annual interest fields on demand',
    (tester) async {
      final store = MoneyStore.memory();
      addTearDown(store.close);
      final books = (await tester.runAsync(() async {
        await store.addBook('Cá nhân');
        return store.books();
      }))!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [storeProvider.overrideWithValue(store)],
          child: MaterialApp(home: DebtForm(books: books)),
        ),
      );
      expect(find.text('%/năm'), findsNothing);
      await tester.tap(find.text('Ngày đáo hạn').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text(debtDateLabel(today)), findsWidgets);
      await tester.tap(find.text('Trả gốc linh hoạt').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trả lãi định kỳ, gốc cuối kỳ').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('%/năm'),
        140,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('%/năm'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'monthly obligations use the selected book and liquid funds and respect privacy',
    (tester) async {
      final store = MoneyStore.memory();
      addTearDown(store.close);
      final (workspace, book) = (await tester.runAsync(() async {
        await store.addBook('Sổ chính');
        final book = rowId((await store.books()).single);
        final cash = await store.addAccount(
          book,
          'Tiền',
          AccountKind.cash,
          initial: 10000000,
        );
        await store.addAccount(
          book,
          'Ngân hàng',
          AccountKind.bank,
          initial: 30000000,
        );
        await store.addAccount(
          book,
          'Ví',
          AccountKind.wallet,
          initial: 10000000,
        );
        await store.addAccount(
          book,
          'Tiết kiệm',
          AccountKind.savings,
          initial: 20000000,
        );
        await store.addAccount(
          book,
          'Đầu tư',
          AccountKind.investment,
          initial: 15000000,
        );
        final day = loanDay(today);
        final due = loanDate(DateTime.utc(day.year, day.month + 1, 0));
        final debt = await store.addAccount(
          book,
          'Khoản vay',
          AccountKind.payable,
          initial: 1000000,
          details: {'due': due},
        );
        await store.addAccount(
          book,
          'Thẻ',
          AccountKind.card,
          initial: 800000,
          details: {'due': due, 'statement_balance': 400000, 'limit': 40000000},
        );
        await store.addAccount(
          book,
          'Phải thu',
          AccountKind.receivable,
          initial: 700000,
          details: {'due': due},
        );
        await store.recordDebtPayment(
          debt: debt,
          funding: cash,
          principal: 100000,
          interest: 0,
          date: today,
          due: due,
        );
        await store.addBook('Sổ phụ');
        final other = rowId((await store.books()).last);
        await store.addAccount(
          other,
          'Tiền bên sổ phụ',
          AccountKind.cash,
          initial: 100000000,
        );
        return (
          Workspace(
            await store.books(),
            await store.accounts(),
            [],
            [],
            [],
            [],
            await store.items('account_details'),
          ),
          book,
        );
      }))!;
      final container = ProviderContainer(
        overrides: [storeProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      container.read(activeBookProvider.notifier).select(book);
      final panel = DebtObligations(workspace: workspace);
      final data = (await tester.runAsync(() => panel.load(store, book)))!;
      expect(
        (data.principal, data.paid, data.remaining, data.cash),
        (1400000, 100000, 1300000, 49900000),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: Scaffold(body: panel)),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();
      final heading = find.text('Nghĩa vụ thanh toán tháng này');
      expect(heading, findsOneWidget);
      expect(find.text('48.600.000 ₫'), findsNothing);
      await tester.tap(heading);
      await tester.pumpAndSettle();
      expect(find.text('48.600.000 ₫'), findsOneWidget);
      container.read(privacyProvider.notifier).toggle();
      await tester.pumpAndSettle();
      expect(find.text('48.600.000 ₫'), findsNothing);
      expect(find.text('••••••'), findsWidgets);
    },
  );
}
