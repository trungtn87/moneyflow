import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyflow/debt.dart';
import 'package:moneyflow/finance.dart';
import 'package:moneyflow/main.dart';
import 'package:moneyflow/store.dart';

import 'debt_test.dart' show detail;

void main() {
  final directory = Platform.environment['MONEYFLOW_CAPTURE_DIR'];

  testWidgets('capture rendered MoneyFlow screens with synthetic ledger data', (
    tester,
  ) async {
    final output = directory!;
    tester.view.physicalSize = const Size(432, 956);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = MoneyStore.memory();
    addTearDown(store.close);
    await tester.runAsync(() async {
      Directory(output).createSync(recursive: true);
      final font = Platform.environment['MONEYFLOW_CAPTURE_FONT']!;
      Future<ByteData> load(String path) async =>
          ByteData.sublistView(await File(path).readAsBytes());
      await (FontLoader('Capture')..addFont(load(font))).load();
      final icons = load(
        'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
      );
      await (FontLoader('MaterialIcons')..addFont(icons)).load();
      await store.addBook('Cá nhân');
      final book = (await store.books()).single['id'] as String;
      final bank = await store.addAccount(
        book,
        'Ngân hàng',
        AccountKind.bank,
        initial: 15000000,
        color: '#2563EB',
      );
      final cash = await store.addAccount(
        book,
        'Tiền mặt',
        AccountKind.cash,
        initial: 5000000,
      );
      final start = loanDay(today);
      final first = anchoredLoanDay(start, 1, start.day);
      final terms = LoanTerms(
        mode: LoanMode.interestOnly,
        start: today,
        firstDue: loanDate(first),
        maturity: loanDate(anchoredLoanDay(first, 6, start.day)),
        months: 1,
        anchor: start.day,
        basis: LoanBasis.periodic,
        flat: false,
        bp: 720,
      );
      await store.addAccount(
        book,
        'Vay ngân hàng',
        AccountKind.payable,
        initial: 500000000,
        initialDate: today,
        details: detail(terms),
      );
      await store.addAccount(
        book,
        'Trần Minh',
        AccountKind.receivable,
        initial: 3800000,
      );
      await store.record(
        Operation.income,
        10000000,
        bank,
        category: 'Lương',
        note: 'Lương tháng này',
      );
      await store.record(
        Operation.expense,
        500000,
        cash,
        category: 'Ăn uống',
        note: 'Mua thực phẩm',
      );
      await store.record(
        Operation.expense,
        1800000,
        bank,
        category: 'Nhà cửa',
        note: 'Tiền nhà',
        fixed: true,
      );
      await store.record(
        Operation.expense,
        120000,
        bank,
        category: 'Di chuyển',
      );
    });
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: ProviderScope(
          overrides: [storeProvider.overrideWithValue(store)],
          child: const MoneyFlow(deviceSecurity: false, fontFamily: 'Capture'),
        ),
      ),
    );
    Future<void> capture(String name) async {
      await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 110)),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 2);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File('$output/$name.png').writeAsBytes(png.buffer.asUint8List());
        image.dispose();
      });
    }

    await capture('01-tong-quan');
    await tester.tap(find.text('Nguồn tiền').last);
    await capture('02-nguon-tien');
    await tester.tap(find.text('Ghi chép').last);
    await capture('03-ghi-chep');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Báo cáo'));
    await capture('04-bao-cao');
    await tester.tap(find.text('Công nợ').last);
    await capture('05-cong-no');
    await tester.tap(find.text('Vay ngân hàng').hitTestable().last);
    await capture('06-chi-tiet-khoan-vay');
    await tester.tap(find.text('Chỉnh sửa').hitTestable());
    await capture('07-chinh-sua-cong-no');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tài sản'));
    await capture('08-tai-san');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Cài đặt'));
    await capture('09-cai-dat');
    await tester.tap(find.text('Quản lý danh mục'));
    await capture('10-danh-muc');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );
    container.read(themeProvider.notifier).select(ThemeMode.dark);
    tester.view.physicalSize = const Size(1152, 800);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Tổng quan'),
      ),
    );
    await capture('11-tong-quan-tablet-toi');
  }, skip: directory == null);
}
