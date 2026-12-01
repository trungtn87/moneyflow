import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyflow/finance.dart';
import 'package:moneyflow/main.dart';
import 'package:moneyflow/store.dart';

void main() {
  testWidgets(
    'dashboard shows actual ledger amounts and hides them on demand',
    (tester) async {
      await tester.view.resetForMoneyFlow();
      final store = MoneyStore.memory();
      addTearDown(store.close);
      await tester.runAsync(() async {
        await store.addBook('Cá nhân');
        final book = (await store.books()).single['id'] as String;
        final cash = await store.addAccount(
          book,
          'Tiền mặt',
          AccountKind.cash,
          initial: 5000000,
        );
        await store.record(
          Operation.expense,
          500000,
          cash,
          category: 'Ăn uống',
        );
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [storeProvider.overrideWithValue(store)],
          child: const MoneyFlow(deviceSecurity: false),
        ),
      );
      await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Tổng tài sản ròng'), findsOneWidget);
      expect(find.text('4.500.000 ₫'), findsWidgets);
      await tester.tap(find.byTooltip('Ẩn hoặc hiện số tiền'));
      await tester.pumpAndSettle();
      expect(find.text('4.500.000 ₫'), findsNothing);
      expect(find.text('••••••'), findsWidgets);
      await tester.tap(find.text('Nguồn tiền').last);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.add), findsOneWidget);
    },
  );
}

extension on TestFlutterView {
  Future<void> resetForMoneyFlow() async {
    physicalSize = const Size(420, 920);
    devicePixelRatio = 1;
    addTearDown(resetPhysicalSize);
    addTearDown(resetDevicePixelRatio);
  }
}
