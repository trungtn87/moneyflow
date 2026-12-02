import 'package:flutter_test/flutter_test.dart';
import 'package:moneyflow/finance.dart';
import 'package:moneyflow/store.dart';

void main() {
  test(
    'unused accounts are deleted by versioned tombstones and replay safely',
    () async {
      final store = MoneyStore.memory();
      final restored = MoneyStore.memory();
      addTearDown(store.close);
      addTearDown(restored.close);
      await store.addBook('Personal');
      final book = (await store.books()).single['id'] as String;
      final unused = await store.addAccount(book, 'Unused', AccountKind.cash);
      final cash = await store.addAccount(
        book,
        'Cash',
        AccountKind.cash,
        initial: 1000,
      );
      final asset = await store.addAccount(
        book,
        'Asset',
        AccountKind.asset,
        initial: 200,
      );
      final totals = FinancialSummary(await store.totals());
      await store.deleteAccount(unused);
      expect(
        (await store.accounts()).any((row) => row['id'] == unused),
        isFalse,
      );
      await expectLater(store.deleteAccount(cash), throwsStateError);
      await expectLater(store.deleteAccount(asset), throwsStateError);
      await expectLater(
        store.record(Operation.expense, 1, unused),
        throwsStateError,
      );
      expect(FinancialSummary(await store.totals()).netWorth, totals.netWorth);
      final events = await store.backupEvents();
      await restored.restoreEvents(events);
      expect(
        (await restored.accounts()).any((row) => row['id'] == unused),
        isFalse,
      );
      expect(
        FinancialSummary(await restored.totals()).netWorth,
        totals.netWorth,
      );
      await expectLater(
        restored.record(Operation.expense, 1, unused),
        throwsStateError,
      );
      expect(await restored.restoreEvents(events), 0);
    },
  );

  test('mistaken opening is corrected by a new posting and archived', () async {
    final store = MoneyStore.memory();
    final restored = MoneyStore.memory();
    addTearDown(store.close);
    addTearDown(restored.close);
    await store.addBook('Personal');
    final book = (await store.books()).single['id'] as String;
    final asset = await store.addAccount(
      book,
      'Mistake',
      AccountKind.asset,
      initial: 10000000,
    );
    await store.cancelOpeningAndArchive(asset);
    final row = (await store.accounts()).singleWhere(
      (row) => row['id'] == asset,
    );
    expect(row['archived'], 1);
    expect(row['balance'], 0);
    expect((await store.transactions(category: asset)).length, 2);
    await expectLater(store.cancelOpeningAndArchive(asset), throwsStateError);
    await restored.restoreEvents(await store.backupEvents());
    expect(FinancialSummary(await restored.totals()).netWorth, 0);
    expect(
      (await restored.accounts()).singleWhere(
        (row) => row['id'] == asset,
      )['archived'],
      1,
    );
  });

  test(
    'category catalog separates direction and preserves posted history',
    () async {
      final store = MoneyStore.memory();
      final restored = MoneyStore.memory();
      addTearDown(store.close);
      addTearDown(restored.close);
      await store.addBook('Personal');
      final book = (await store.books()).single['id'] as String;
      final cash = await store.addAccount(
        book,
        'Cash',
        AccountKind.cash,
        initial: 1000,
      );
      final expense = await store.addCategory(
        book,
        AccountKind.expense,
        'Custom',
      );
      final income = await store.addCategory(
        book,
        AccountKind.income,
        'Custom',
      );
      expect(expense, isNot(income));
      await expectLater(
        store.addCategory(book, AccountKind.expense, 'custom'),
        throwsStateError,
      );
      await store.renameCategory(expense, 'New', icon: 'food');
      await store.record(Operation.expense, 100, cash, category: 'New');
      await expectLater(
        store.renameCategory(expense, 'Other'),
        throwsStateError,
      );
      await expectLater(store.deleteAccount(expense), throwsStateError);
      await store.renameCategory(expense, 'New', archived: true);
      await store.deleteAccount(income);
      final events = await store.backupEvents();
      await restored.restoreEvents(events);
      final rows = await restored.accounts();
      final category = rows.singleWhere((row) => row['id'] == expense);
      expect(category['name'], 'New');
      expect(category['archived'], 1);
      expect(category['icon'], 'food');
      expect(rows.any((row) => row['id'] == income), isFalse);
      expect(FinancialSummary(await restored.totals()).expense, 100);
      expect(FinancialSummary(await restored.totals()).money, 900);
      await restored.renameCategory(expense, 'New', archived: false);
      expect(
        (await restored.accounts()).singleWhere(
          (row) => row['id'] == expense,
        )['archived'],
        0,
      );
    },
  );
}
