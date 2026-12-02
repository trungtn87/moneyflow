import 'dart:io';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyflow/backup.dart';
import 'package:moneyflow/debt.dart';
import 'package:moneyflow/finance.dart';
import 'package:moneyflow/store.dart';
import 'package:sqlite3/sqlite3.dart';

LoanTerms terms({
  LoanMode mode = LoanMode.interestOnly,
  LoanBasis basis = LoanBasis.periodic,
  bool flat = false,
  int bp = 720,
  List<LoanRate> rates = const [],
}) => LoanTerms(
  mode: mode,
  start: '2026-11-06',
  firstDue: '2026-12-06',
  maturity: '2027-06-06',
  months: 1,
  anchor: 6,
  basis: basis,
  flat: flat,
  bp: bp,
  rates: rates,
);

DataRowMap detail(LoanTerms terms) => {
  'name': 'Vay ngân hàng',
  'due': terms.maturity,
  'note': '',
  'limit': 0,
  'statement_day': 1,
  'minimum': 0,
  'statement_balance': 0,
  'interest_bp': terms.bp,
  'installments': 0,
  'method': '',
  'asset_type': '',
  'quantity': '',
  'loan': terms.toJson(),
};

Future<void> correct(MoneyStore store, String account, int amount) =>
    store.editAccount(
      account,
      'Công nợ',
      archived: false,
      position: 0,
      color: '#16805D',
      icon: 'wallet',
      initial: amount,
    );

void main() {
  test('bank fixture has seven periods and exactly one maturity principal', () {
    final periods = loanSchedule(
      terms(),
      original: 500000000,
      movements: [(date: '2026-11-06', principal: 500000000)],
      today: '2026-11-06',
    );
    expect(periods.map((p) => p.total), [
      ...List.filled(6, 3000000),
      503000000,
    ]);
    expect(periods.fold<int>(0, (total, p) => total + p.total), 521000000);
  });

  test('quarterly interest and dates remain aligned to the first payment', () {
    List<LoanPeriod> schedule(int anchor) => loanSchedule(
      LoanTerms(
        mode: LoanMode.interestOnly,
        start: '2026-09-15',
        firstDue: '2026-12-15',
        maturity: '2027-06-15',
        months: 3,
        anchor: anchor,
        basis: LoanBasis.periodic,
        flat: false,
        bp: 950,
      ),
      original: 180000000,
      movements: [(date: '2026-09-15', principal: 180000000)],
      today: '2026-12-02',
    );
    final periods = schedule(15);
    expect(periods.map((p) => p.due), [
      '2026-12-15',
      '2027-03-15',
      '2027-06-15',
    ]);
    expect(periods.map((p) => p.total), [
      4275000,
      4275000,
      184275000,
    ]);
    // Legacy contracts can have a different stored anchor. Their first
    // full quarter must not be divided by an artificially long period.
    expect(schedule(1).first.interest, 4275000);
  });

  test('inverse annual rates use the actual contract basis', () {
    int infer(
      LoanBasis basis, {
      int months = 1,
      int interest = 3000000,
      int? days,
    }) => inferLoanRate(
      principal: 500000000,
      interest: interest,
      months: months,
      basis: basis,
      days: days,
    );
    expect(infer(LoanBasis.periodic), 720);
    expect(infer(LoanBasis.act365, days: 30), 730);
    expect(
      () => inferLoanRate(
        principal: 1,
        interest: maxPosting,
        months: 1,
        basis: LoanBasis.act365,
        days: 1,
      ),
      throwsArgumentError,
    );
    expect(infer(LoanBasis.act360, days: 30), 720);
    expect(infer(LoanBasis.periodic, months: 3, interest: 9000000), 720);
    expect(infer(LoanBasis.periodic, months: 12, interest: 36000000), 720);
    expect(infer(LoanBasis.act365, days: 30, interest: 0), 0);
    expect(() => infer(LoanBasis.act365), throwsArgumentError);
    expect(() => infer(LoanBasis.periodic, interest: -1), throwsArgumentError);
    expect(
      () => inferLoanRate(
        principal: 0,
        interest: 1,
        months: 1,
        basis: LoanBasis.periodic,
      ),
      throwsArgumentError,
    );
  });

  test('ACT/365 splits accrued interest at principal and rate changes', () {
    final periods = loanSchedule(
      terms(
        basis: LoanBasis.act365,
        bp: 730,
        rates: [(effective: '2026-11-26', bp: 1460)],
      ),
      original: 500000000,
      movements: [
        (date: '2026-11-06', principal: 500000000),
        (date: '2026-11-16', principal: -100000000),
      ],
      today: '2026-11-06',
    );
    expect(periods.first.interest, 3400000);
    expect(periods.last.principal, 400000000);
  });

  test('installments preserve end-of-month anchor and declining/flat principal bases', () {
    List<LoanPeriod> schedule(bool flat, {int bp = 1200}) => loanSchedule(
      LoanTerms(
        mode: LoanMode.installment,
        start: '2023-12-31',
        firstDue: '2024-01-31',
        maturity: '2024-03-31',
        months: 1,
        anchor: 31,
        basis: LoanBasis.periodic,
        flat: flat,
        bp: bp,
      ),
      original: 300000,
      movements: [(date: '2023-12-31', principal: 300000)],
      today: '2024-01-01',
    );
    expect(schedule(false).map((p) => p.due), [
      '2024-01-31',
      '2024-02-29',
      '2024-03-31',
    ]);
    expect(schedule(false).map((p) => p.principal), [100000, 100000, 100000]);
    expect(schedule(false).map((p) => p.interest), [3000, 2000, 1000]);
    expect(schedule(true).map((p) => p.interest), [3000, 3000, 3000]);
    expect(schedule(false, bp: 0).map((p) => p.interest), [0, 0, 0]);
    expect(
      loanDate(anchoredLoanDay(loanDay('2025-01-30'), 1, 30)),
      '2025-02-28',
    );
    expect(
      loanDate(anchoredLoanDay(loanDay('2025-02-28'), 1, 30)),
      '2025-03-30',
    );
  });

  test('opening corrections preserve ledger amounts, audit, restart and v1 backup restore', () async {
    final temp = await Directory.systemTemp.createTemp();
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/debt.db');
    var store = MoneyStore(NativeDatabase(file));
    await store.addBook('Cá nhân');
    final book = (await store.books()).single['id'] as String;
    final cash = await store.addAccount(
      book,
      'Tiền',
      AccountKind.cash,
      initial: 5000000,
    );
    final debt = await store.addAccount(
      book,
      'Khoản vay',
      AccountKind.payable,
      initial: 180000,
    );
    await store.record(Operation.repay, 200000, cash, counterpart: debt);
    await store.record(
      Operation.borrowingInterest,
      12000,
      cash,
      counterpart: debt,
    );
    final before = FinancialSummary(await store.totals());
    await correct(store, debt, 1800000);
    expect(await store.debtBalance(debt), 1600000);
    final after = FinancialSummary(await store.totals());
    expect(after.money, before.money);
    expect(after.expense, before.expense);
    expect(after.income, before.income);
    expect(after.netWorth - before.netWorth, -1620000);
    await store.record(Operation.borrow, 100000, cash, counterpart: debt);
    await correct(store, debt, 2000000);
    expect(await store.debtActivity(debt, AccountKind.payable), (
      2100000,
      200000,
    ));
    await expectLater(correct(store, debt, 0), throwsStateError);
    await expectLater(correct(store, debt, -1), throwsArgumentError);
    await expectLater(
      correct(store, debt, maxPosting + 1),
      throwsArgumentError,
    );
    await store.close();

    // Re-open the populated database through the additive v1 -> v2 upgrade.
    final old = sqlite3.open(file.path);
    old.execute('DROP INDEX transactions_counterpart');
    old.execute('DROP INDEX transactions_effective_opening');
    old.execute('PRAGMA user_version=1');
    old.close();
    store = MoneyStore(NativeDatabase(file));
    addTearDown(store.close);
    expect(await store.debtBalance(debt), 1900000);
    expect(await store.debtOpeningAmount(debt), 2000000);
    expect((await store.debtHistory(debt)).length, 4);
    expect((await store.debtHistory(debt, audit: true)).length, 8);
    expect(
      await store.rows(
        'SELECT transaction_id FROM entries GROUP BY transaction_id HAVING SUM(debit-credit)<>0',
      ),
      isEmpty,
    );
    final fixture = Platform.environment['MONEYFLOW_DEBT_FIXTURE'];
    if (fixture != null) {
      await File(fixture).writeAsString(jsonEncode(await store.backupEvents()));
    }
    final restored = MoneyStore.memory();
    addTearDown(restored.close);
    const backup = BackupCodec();
    final data = await backup.encode(
      await store.backupEvents(),
      passphrase: 'Synthetic test backup',
    );
    final events = await backup.decode(
      data,
      passphrase: 'Synthetic test backup',
    );
    expect(await restored.restoreEvents(events), events.length);
    expect(await restored.restoreEvents(events), 0);
    expect(await restored.debtOpeningAmount(debt), 2000000);
    expect(await restored.debtBalance(debt), 1900000);
    expect(
      await restored.debtHistory(debt, audit: true),
      await store.debtHistory(debt, audit: true),
    );
  });

  test(
    'receivable correction and card zero-to-positive-to-zero retain polarity',
    () async {
      final store = MoneyStore.memory();
      addTearDown(store.close);
      await store.addBook('Sổ');
      final book = (await store.books()).single['id'] as String;
      final cash = await store.addAccount(book, 'Tiền', AccountKind.cash);
      final debt = await store.addAccount(
        book,
        'Phải thu',
        AccountKind.receivable,
        initial: 180000,
      );
      await store.record(Operation.collect, 200000, cash, counterpart: debt);
      final before = FinancialSummary(await store.totals());
      await correct(store, debt, 1800000);
      expect(await store.debtBalance(debt), 1600000);
      expect(
        FinancialSummary(await store.totals()).netWorth - before.netWorth,
        1620000,
      );
      final card = await store.addAccount(book, 'Thẻ', AccountKind.card);
      await correct(store, card, 300000);
      expect(await store.debtOpeningAmount(card), 300000);
      await correct(store, card, 0);
      expect(await store.debtOpeningAmount(card), 0);
      expect(await store.debtBalance(card), 0);
      expect(await store.debtHistory(card), isEmpty);
      expect(await store.debtHistory(card, audit: true), hasLength(2));
    },
  );

  test('linked partial payment, actual interest, edit and cancellation follow effective ledger', () async {
    final store = MoneyStore.memory();
    addTearDown(store.close);
    await store.addBook('Sổ');
    final book = (await store.books()).single['id'] as String;
    final cash = await store.addAccount(
      book,
      'Tiền',
      AccountKind.bank,
      initial: 5000000,
    );
    final debt = await store.addAccount(
      book,
      'Vay ngân hàng',
      AccountKind.payable,
      initial: 500000000,
      initialDate: '2026-11-06',
      details: detail(terms()),
    );
    final outboxBeforePreview = await store.backupEvents();
    expect(
      (await store.debtPeriods(debt, '2026-12-06')).first.interest,
      3000000,
    );
    expect(await store.backupEvents(), outboxBeforePreview);
    await store.recordDebtPayment(
      debt: debt,
      funding: cash,
      principal: 0,
      interest: 3000000,
      date: '2026-12-01',
      due: '2026-12-06',
      actualInterest: 3200000,
    );
    expect(await store.debtBalance(debt), 500000000);
    var summary = FinancialSummary(await store.totals());
    expect((summary.money, summary.expense), (2000000, 3000000));
    final payment = (await store.debtHistory(debt)).first['id'] as String;
    expect(
      (await store.debtPeriods(debt, '2026-12-07')).first.interestLeft,
      200000,
    );
    await store.revise(payment, amount: 3200000);
    final period = (await store.debtPeriods(debt, '2026-12-07')).first;
    expect(period.remaining, 0);
    final effective = (await store.debtHistory(debt)).first['id'] as String;
    await store.revise(effective);
    expect(
      (await store.debtPeriods(debt, '2026-12-07')).first.interestLeft,
      3200000,
    );
    await store.recordDebtPayment(
      debt: debt,
      funding: cash,
      principal: 100000,
      interest: 0,
      date: '2026-12-07',
    );
    expect(await store.debtBalance(debt), 499900000);
    summary = FinancialSummary(await store.totals());
    expect((summary.money, summary.expense), (4900000, 0));
  });

  test('extension and refinance preserve past terms and record only confirmed flows', () async {
    final store = MoneyStore.memory();
    addTearDown(store.close);
    await store.addBook('Sổ');
    final book = (await store.books()).single['id'] as String;
    final cash = await store.addAccount(
      book,
      'Tiền',
      AccountKind.bank,
      initial: 600000000,
    );
    final debt = await store.addAccount(
      book,
      'Vay ngân hàng',
      AccountKind.payable,
      initial: 500000000,
      initialDate: '2026-11-06',
      details: detail(terms(bp: 0)),
    );
    final next = LoanTerms(
      mode: LoanMode.interestOnly,
      start: '2027-06-06',
      firstDue: '2027-07-06',
      maturity: '2027-08-06',
      months: 1,
      anchor: 6,
      basis: LoanBasis.periodic,
      flat: true,
      bp: 0,
    );
    await store.extendDebt(debt, next);
    expect(FinancialSummary(await store.totals()).money, 600000000);
    final schedule = await store.debtPeriods(debt, '2027-06-06');
    expect(schedule.where((p) => p.principal > 0).map((p) => p.due), [
      '2027-08-06',
    ]);
    final flexible = detail(next)..remove('loan');
    await store.refinanceDebt(
      debt: debt,
      funding: cash,
      principal: 500000000,
      interest: 0,
      newPrincipal: 400000000,
      date: '2027-08-06',
      name: 'Khoản vay mới',
      details: flexible,
      due: '2027-08-06',
    );
    expect(await store.debtBalance(debt), 0);
    final renewed =
        (await store.accounts()).singleWhere(
              (row) => row['name'] == 'Khoản vay mới',
            )['id']
            as String;
    expect(await store.debtBalance(renewed), 400000000);
    expect((await store.debtDetails(renewed))['replaces_debt'], debt);
    expect(FinancialSummary(await store.totals()).money, 500000000);
    expect((await store.debtPeriods(debt, '2027-08-06')).last.remaining, 0);
  });

  test(
    'offline opening groups replay on a second device and resolve as a unit',
    () async {
      final first = MoneyStore.memory();
      final second = MoneyStore.memory();
      addTearDown(first.close);
      addTearDown(second.close);
      await first.addBook('Cá nhân');
      final book = (await first.books()).single['id'] as String;
      final debt = await first.addAccount(
        book,
        'Vay',
        AccountKind.payable,
        initial: 180000,
      );
      final initial = await first.backupEvents();
      List<DataRowMap> cloud(List<DataRowMap> events, int after) => [
        for (var i = 0; i < events.length; i++)
          {'cursor': '${after + i + 1}', 'mutation': events[i]},
      ];
      await second.receiveEvents(
        cloud(initial, 0),
        '${initial.length}',
        finalPage: true,
      );
      await correct(first, debt, 1800000);
      await correct(second, debt, 1900000);
      final winner = (await first.backupEvents()).last;
      final rejected = (await second.pending()).single;
      await second.receiveAcks(
        [rejected],
        [
          {'id': rejected['id'], 'status': 'conflict'},
        ],
      );
      final tip = '${initial.length + 1}';
      await second.receiveEvents(
        cloud([winner], initial.length),
        tip,
        finalPage: true,
      );
      expect(await second.debtOpeningAmount(debt), 1900000);
      final offlineBackup = await second.backupEvents();
      final restored = MoneyStore.memory();
      addTearDown(restored.close);
      await restored.restoreEvents(offlineBackup);
      expect(await restored.debtOpeningAmount(debt), 1900000);
      await second.resolveRemote(rejected['id'] as String);
      expect(await second.debtOpeningAmount(debt), 1800000);
      expect(await second.pending(), isEmpty);
      expect(
        await second.debtHistory(debt, audit: true),
        await first.debtHistory(debt, audit: true),
      );
    },
  );

  test(
    'reminder dates are deduplicated and completed loans cancel milestones',
    () {
      final row = LoanPeriod('2026-12-15', 500, 30, (
        principal: 0,
        interest: 0,
      ));
      final dates = loanReminders(
        periods: [row],
        maturity: row.due,
        today: '2026-12-01',
        interestDays: [1, 3, 7],
        maturityDays: [7, 15, 30],
      );
      expect(
        dates.where((value) => value.target == '2026-12-08'),
        hasLength(1),
      );
      expect(dates.where((value) => value.overdue).single.target, '2026-12-16');
      expect(
        loanReminders(
          periods: [
            const LoanPeriod('2026-12-15', 500, 30, (
              principal: 500,
              interest: 30,
            )),
          ],
          maturity: row.due,
          today: '2026-12-01',
          interestDays: [1],
          maturityDays: [7],
        ),
        isEmpty,
      );
    },
  );

  test('late partial installment stays at contracted principal and does not double count arrears', () async {
    final store = MoneyStore.memory();
    addTearDown(store.close);
    await store.addBook('Sổ QA');
    final book = (await store.books()).single['id'] as String;
    final money = await store.addAccount(
      book,
      'Tiền mặt QA',
      AccountKind.cash,
      initial: 1000000,
    );
    const terms = LoanTerms(
      mode: LoanMode.installment,
      start: '2024-01-31',
      firstDue: '2024-02-29',
      maturity: '2024-04-30',
      months: 1,
      anchor: 31,
      basis: LoanBasis.periodic,
      flat: false,
      bp: 0,
    );
    final debt = await store.addAccount(
      book,
      'Vay QA',
      AccountKind.payable,
      initial: 300000,
      initialDate: terms.start,
      details: {'loan': terms.toJson(), 'due': terms.maturity},
    );
    await store.recordDebtPayment(
      debt: debt,
      funding: money,
      principal: 50000,
      interest: 0,
      date: '2024-03-07',
      due: '2024-02-29',
    );
    final periods = await store.debtPeriods(debt, '2024-03-08');
    expect(periods.map((p) => p.principal), [100000, 100000, 100000]);
    expect(periods.map((p) => p.principalLeft), [50000, 100000, 100000]);
    expect(periods.first.status('2024-03-08'), 'Quá hạn · Đã trả một phần');
  });

  test('settlement allocates actual interest across overdue periods and closes forecasts', () async {
    final store = MoneyStore.memory();
    addTearDown(store.close);
    await store.addBook('Sổ QA');
    final book = (await store.books()).single['id'] as String;
    final money = await store.addAccount(
      book,
      'Tiền mặt QA',
      AccountKind.cash,
      initial: 700000000,
    );
    const terms = LoanTerms(
      mode: LoanMode.interestOnly,
      start: '2026-11-06',
      firstDue: '2026-12-06',
      maturity: '2027-06-06',
      months: 1,
      anchor: 6,
      basis: LoanBasis.periodic,
      flat: false,
      bp: 720,
    );
    final debt = await store.addAccount(
      book,
      'Vay QA',
      AccountKind.payable,
      initial: 500000000,
      initialDate: terms.start,
      details: {'loan': terms.toJson(), 'due': terms.maturity},
    );
    await store.recordDebtPayment(
      debt: debt,
      funding: money,
      principal: 500000000,
      interest: 7000000,
      date: '2027-01-16',
      due: '2027-06-06',
      settle: true,
    );
    final periods = await store.debtPeriods(debt, '2027-01-17');
    expect(await store.debtBalance(debt), 0);
    expect(periods.map((p) => p.interest), [3000000, 3000000, 1000000]);
    expect(periods.every((p) => p.remaining == 0), isTrue);
    final summary = FinancialSummary(await store.totals());
    expect((summary.money, summary.expense), (193000000, 7000000));
  });
}
