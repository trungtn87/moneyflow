import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyflow/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'starts without a cloud account and posts an expense on Android',
    (tester) async {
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
      await tester.enterText(
        find.widgetWithText(TextField, 'Số tiền'),
        '500000',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await waitFor(tester, find.text('4.500.000 ₫'));
    },
  );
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
