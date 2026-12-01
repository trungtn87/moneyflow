import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneyflow/finance.dart';
import 'package:moneyflow/store.dart';

void main() {
  test(
    'three years of reports reconcile with their monthly drill-down',
    () async {
      final store = MoneyStore.memory();
      addTearDown(store.close);
      await store.addBook('Kiểm thử báo cáo');
      final book = (await store.books()).single['id'] as String;
      final cash = await store.addAccount(book, 'Tiền mặt', AccountKind.cash);
      const months = 36;
      const expensesPerMonth = 100;
      const income = 10000000;
      const expense = 15000;

      for (var month = 0; month < months; month++) {
        final date = DateTime.utc(
          2023,
          month + 1,
          1,
        ).toIso8601String().substring(0, 10);
        await store.record(Operation.income, income, cash, date: date);
        for (var index = 0; index < expensesPerMonth; index++) {
          await store.record(Operation.expense, expense, cash, date: date);
        }
      }

      final query = Stopwatch()..start();
      final history = await store.totals(book: book, byMonth: true);
      final december = await store.transactions(
        book: book,
        from: '2025-12-01',
        until: '2026-01-01',
        report: ReportEntries.expense,
      );
      query.stop();
      final periods = {for (final row in history) row['period']};
      final summary = FinancialSummary(history);
      expect(periods.length, months);
      expect(summary.income, income * months);
      expect(summary.expense, expense * expensesPerMonth * months);
      expect(summary.netWorth, (income - expense * expensesPerMonth) * months);
      expect(december.length, expensesPerMonth);
      expect(december.every((row) => row['amount'] == expense), isTrue);
      // Timing is informational because CI hosts and Android devices differ.
      stdout.writeln(
        'SQLite report and drill-down for ${months * (1 + expensesPerMonth)} '
        'transactions took ${query.elapsedMilliseconds} ms.',
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
