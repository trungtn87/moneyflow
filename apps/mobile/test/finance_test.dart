import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneyflow/finance.dart';
import 'package:moneyflow/store.dart';

void main() {
  late MoneyStore store;
  late String book;
  setUp(() async {
    store = MoneyStore.memory();
    await store.addBook('Kiểm thử');
    book = (await store.books()).single['id'] as String;
  });
  tearDown(() => store.close());

  test(
    'Vietnam VND acceptance totals reconcile with immutable entries',
    () async {
      final fixture = jsonDecode(
        File('../../packages/contracts/fixtures/vietnam-ledger.json')
            .readAsStringSync(),
      );
      final accounts = {
        'cash': await store.addAccount(
          book,
          'Tiền mặt',
          AccountKind.cash,
          initial: fixture['opening']['cash'],
        ),
        'bank': await store.addAccount(
          book,
          'Ngân hàng',
          AccountKind.bank,
          initial: fixture['opening']['bank'],
        ),
        'payable': await store.addAccount(
          book,
          'Phải trả',
          AccountKind.payable,
        ),
        'receivable': await store.addAccount(
          book,
          'Phải thu',
          AccountKind.receivable,
        ),
      };
      for (final op in fixture['operations']) {
        await store.record(
          Operation.values.byName(op[0]),
          op[1],
          accounts[op[2]]!,
          counterpart: accounts[op[3]],
        );
      }
      final result = FinancialSummary(await store.totals());
      expect({
        'money': result.money,
        'receivable': result.receivable,
        'payable': result.payable,
        'netWorth': result.netWorth,
        'income': result.income,
        'expense': result.expense,
      }, fixture['expected']);
      expect(
        await store.rows(
          'SELECT transaction_id FROM entries GROUP BY transaction_id HAVING SUM(debit-credit)<>0',
        ),
        isEmpty,
      );
    },
  );

  test(
    'expense source correction restores old funds and debits new funds',
    () async {
      final cash = await store.addAccount(
        book,
        'Tiền mặt',
        AccountKind.cash,
        initial: 500000,
      );
      final bank = await store.addAccount(
        book,
        'Ngân hàng',
        AccountKind.bank,
        initial: 300000,
      );
      final tx = await store.record(Operation.expense, 95000, cash);
      await store.addBook('Sổ khác');
      final otherBook = (await store.books()).firstWhere(
        (b) => b['id'] != book,
      );
      final other = await store.addAccount(
        otherBook['id'] as String,
        'Ví khác',
        AccountKind.cash,
      );
      await expectLater(
        store.revise(tx, amount: 95000, source: other),
        throwsArgumentError,
      );
      await store.revise(tx, amount: 95000, source: bank);
      final accounts = {
        for (final a in await store.accounts(book))
          a['id'] as String: a['balance'],
      };
      expect((accounts[cash], accounts[bank]), (500000, 205000));
      final summary = FinancialSummary(await store.totals(book: book));
      expect(summary.expense, 95000);
      final current = (await store.transactions(book: book))
          .singleWhere((t) => t['operation'] == 'expense');
      expect(current['source_id'], bank);
      expect(
        (await store.transactions(
          book: book,
          history: true,
        )).where((t) => t['operation'] == 'expense'),
        hasLength(3),
      );
      expect(
        await store.rows(
          'SELECT transaction_id FROM entries GROUP BY transaction_id HAVING SUM(debit-credit)<>0',
        ),
        isEmpty,
      );
    },
  );

  test('card purchase and payment charge an expense once', () async {
    final cash = await store.addAccount(
      book,
      'Ngân hàng',
      AccountKind.bank,
      initial: 500,
    );
    final card = await store.addAccount(book, 'Thẻ', AccountKind.card);
    await store.record(Operation.expense, 300, card);
    await store.record(Operation.payCard, 200, cash, counterpart: card);
    final result = FinancialSummary(await store.totals());
    expect(
      (result.money, result.cards, result.expense, result.netWorth),
      (300, 100, 300, 200),
    );
  });

  test(
    'cross-book transfer and fee reconcile; reversal preserves original month',
    () async {
      await store.addBook('Gia đình');
      final books = await store.books();
      final other = books.firstWhere((b) => b['id'] != book)['id'] as String;
      final cash = await store.addAccount(
        book,
        'Tiền',
        AccountKind.cash,
        initial: 500,
      );
      final bank = await store.addAccount(other, 'Ngân hàng', AccountKind.bank);
      final tx = await store.record(
        Operation.transfer,
        100,
        cash,
        counterpart: bank,
        fee: 5,
        date: '2024-12-31',
      );
      expect(FinancialSummary(await store.totals()).expense, 5);
      await store.revise(tx, amount: 120, note: 'Sửa', date: '2025-01-01');
      expect(
        FinancialSummary(await store.totals(until: '2025-01-01')).expense,
        0,
      );
      expect(
        FinancialSummary(await store.totals(from: '2025-01-01')).expense,
        5,
      );
      final current = (await store.transactions()).firstWhere(
        (r) => r['operation'] == 'transfer',
      );
      await store.revise(current['id'] as String);
      expect(FinancialSummary(await store.totals()).netWorth, 500);
      expect(
        (await store.transactions(history: true))
            .where((r) => r['operation'] == 'transfer'),
        hasLength(4),
      );
    },
  );

  test('split, invalid mutation rollback, refund and revaluation', () async {
    final cash = await store.addAccount(
      book,
      'Tiền',
      AccountKind.cash,
      initial: 1000,
    );
    final asset = await store.addAccount(book, 'Vàng', AccountKind.asset);
    await store.record(
      Operation.expense,
      100,
      cash,
      splits: [(name: 'A', amount: 60), (name: 'B', amount: 40)],
    );
    final outbox = await store.rows('SELECT * FROM outbox');
    await expectLater(
      store.record(
        Operation.expense,
        100,
        cash,
        splits: [(name: 'Sai', amount: 10)],
      ),
      throwsArgumentError,
    );
    expect(await store.rows('SELECT * FROM outbox'), outbox);
    await store.record(Operation.refund, 20, cash, category: 'A');
    await store.record(Operation.buyAsset, 250, cash, counterpart: asset);
    await store.record(Operation.revalue, 50, asset);
    final result = FinancialSummary(await store.totals());
    expect(
      (
        result.money,
        result.assets,
        result.income,
        result.expense,
        result.netWorth,
      ),
      (670, 300, 0, 80, 970),
    );
  });

  test('business day uses UTC +07 across a year boundary', () {
    expect(businessDate(DateTime.parse('2025-12-31T17:00:00Z')), '2026-01-01');
  });
  test(
    'partial asset purchase and sale preserve exact quantity and realized gain',
    () async {
      final source = await store.addAccount(
        book,
        'Tiền',
        AccountKind.cash,
        initial: 1000,
      );
      final asset = await store.addAccount(book, 'Vàng', AccountKind.asset);
      await store.record(
        Operation.buyAsset,
        200,
        source,
        counterpart: asset,
        assetUnits: parseAssetUnits('1,25'),
      );
      final sale = await store.record(
        Operation.sellAsset,
        90,
        source,
        counterpart: asset,
        assetUnits: parseAssetUnits('0.375'),
        carryingValue: 60,
      );
      expect(await store.assetActivity(asset), (parseAssetUnits('0.875'), 30));
      expect(FinancialSummary(await store.totals()).netWorth, 1030);
      await store.revise(sale);
      expect(await store.assetActivity(asset), (parseAssetUnits('1.25'), 0));
      expect(FinancialSummary(await store.totals()).netWorth, 1000);
    },
  );
  test('installment purchases retain one expense while card payments settle principal', () async {
    final bank = await store.addAccount(
      book,
      'Ngân hàng',
      AccountKind.bank,
      initial: 2000,
    );
    final card = await store.addAccount(book, 'Thẻ', AccountKind.card);
    const plan = (periods: 3, firstDue: '2026-02-28', annualBasisPoints: 1200);
    await store.record(
      Operation.expense,
      1000,
      card,
      cardPlan: plan,
      note: 'Mua hàng',
      date: '2026-01-31',
    );
    for (final amount in [334, 333, 333]) {
      await store.record(Operation.payCard, amount, bank, counterpart: card);
    }
    final records = await store.cardPurchasesOnInstallment(card);
    expect(records, hasLength(1));
    final input = jsonDecode(records.single['input'] as String);
    expect(cardInstallmentFromJson(input['cardPlan']), plan);
    final balances = FinancialSummary(await store.totals());
    expect(
      (balances.money, balances.cards, balances.expense, balances.netWorth),
      (1000, 0, 1000, 1000),
    );
  });
  test(
    'report details show effective entries that contribute to each figure',
    () async {
      await store.addBook('Gia đình');
      final otherBook =
          (await store.books()).firstWhere((row) => row['id'] != book)['id']
              as String;
      final bank = await store.addAccount(
        book,
        'Ngân hàng',
        AccountKind.bank,
        initial: 1000,
        initialDate: '2026-01-01',
      );
      final wallet = await store.addAccount(
        otherBook,
        'Ví',
        AccountKind.wallet,
      );
      final incoming = await store.record(
        Operation.income,
        200,
        bank,
        date: '2026-02-01',
      );
      final old = await store.record(
        Operation.expense,
        30,
        bank,
        date: '2026-02-02',
      );
      await store.revise(old, amount: 40, date: '2026-02-02');
      final transfer = await store.record(
        Operation.transfer,
        70,
        bank,
        counterpart: wallet,
        date: '2026-02-03',
      );
      final refund = await store.record(
        Operation.refund,
        50,
        bank,
        date: '2026-02-04',
      );
      await store.record(Operation.income, 150, bank, date: '2026-03-01');
      const from = '2026-02-01';
      const until = '2026-03-01';
      final credits = await store.transactions(
        book: book,
        from: from,
        until: until,
        report: ReportEntries.income,
      );
      expect(credits.map((e) => e['id']), [incoming]);
      final expenses = await store.transactions(
        book: book,
        from: from,
        until: until,
        report: ReportEntries.expense,
        history: true,
      );
      expect(expenses.map((e) => e['operation']), ['refund', 'expense']);
      expect(expenses.map((e) => e['id']), isNot(contains(old)));
      expect(
        FinancialSummary(
          await store.totals(book: book, from: from, until: until),
        ).expense,
        -10,
      );
      final consolidated = await store.transactions(
        until: until,
        report: ReportEntries.netWorth,
      );
      expect(consolidated.map((e) => e['id']), isNot(contains(transfer)));
      expect(consolidated.map((e) => e['operation']), contains('opening'));
      final scoped = await store.transactions(
        book: otherBook,
        until: until,
        report: ReportEntries.netWorth,
      );
      expect(scoped.map((e) => e['id']), [transfer]);
      final accountFlow = await store.transactions(
        category: bank,
        until: until,
        report: ReportEntries.fundingFlow,
      );
      expect(
        accountFlow.map((e) => e['operation']),
        isNot(contains('opening')),
      );
      expect(
        accountFlow.map((e) => e['id']),
        containsAll([incoming, refund, transfer]),
      );
    },
  );
}
