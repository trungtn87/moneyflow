import 'dart:convert';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'finance.dart';
import 'main.dart';
import 'planning.dart';
import 'store.dart';

class LedgerInsights extends ConsumerWidget {
  const LedgerInsights({
    super.key,
    required this.workspace,
    required this.book,
    required this.period,
  });
  final Workspace workspace;
  final String? book;
  final String period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    final hidden = ref.watch(privacyProvider);
    final latest = period;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionLabel('Biến động tài sản ròng'),
        FutureBuilder(
          future: store.totals(
            book: book,
            until: nextMonth(period),
            byMonth: true,
          ),
          builder: (context, snapshot) {
            if (hidden) {
              return const Panel(child: Text('Số tiền đang được ẩn.'));
            }
            final groups = <String, List<DataRowMap>>{};
            for (final row in snapshot.data ?? <DataRowMap>[]) {
              groups.putIfAbsent(row['period'] as String, () => []).add(row);
            }
            if (groups.isEmpty) {
              return const Panel(child: Text('Chưa có dữ liệu.'));
            }
            var balance = 0;
            final values = <({String month, int amount})>[
              for (final group in groups.entries)
                (
                  month: group.key,
                  amount: balance += FinancialSummary(group.value).netWorth,
                ),
            ].reversed.take(12).toList().reversed.toList();
            return Panel(
              child: Column(
                children: [
                  SizedBox(
                    height: 132,
                    child: LineChart(
                      LineChartData(
                        gridData: const FlGridData(drawVerticalLine: false),
                        titlesData: const FlTitlesData(show: false),
                        borderData: FlBorderData(show: false),
                        lineTouchData: LineTouchData(
                          touchCallback: (event, response) {
                            final index =
                                response?.lineBarSpots?.firstOrNull?.spotIndex;
                            if (event is FlTapUpEvent && index != null) {
                              netWorthHistory(context, values[index].month);
                            }
                          },
                        ),
                        lineBarsData: [
                          LineChartBarData(
                            color: green,
                            barWidth: 3,
                            spots: [
                              for (var i = 0; i < values.length; i++)
                                FlSpot(
                                  i.toDouble(),
                                  values[i].amount.toDouble(),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  for (final value in values.reversed.take(3))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(value.month),
                      trailing: AmountText(value.amount),
                      onTap: () => netWorthHistory(context, value.month),
                    ),
                ],
              ),
            );
          },
        ),
        const SectionLabel('Chi phí cố định và phát sinh'),
        FutureBuilder(
          future: store.expensesByFrequency(
            book: book,
            from: monthStart(latest),
            until: nextMonth(latest),
          ),
          builder: (context, snapshot) {
            final split = snapshot.data ?? (0, 0);
            return Panel(
              child: Column(
                children: [
                  _Measure('Chi phí cố định', split.$1),
                  _Measure('Chi phí phát sinh', split.$2),
                ],
              ),
            );
          },
        ),
        const SectionLabel('So sánh với tháng trước'),
        FutureBuilder(
          future: _monthlyComparison(store, book, latest),
          builder: (context, snapshot) {
            final comparison = snapshot.data ?? (0, 0);
            return Panel(
              child: Column(
                children: [
                  _Measure('Chênh lệch thu nhập', comparison.$1),
                  _Measure('Chênh lệch chi tiêu', comparison.$2),
                ],
              ),
            );
          },
        ),
        const SectionLabel('Dòng tiền dự kiến'),
        Panel(
          child: Column(
            children: [
              for (final days in [7, 30, 90])
                _Measure('$days ngày tới', _projectedFlow(workspace, days)),
            ],
          ),
        ),
        const SectionLabel('Tiến độ công nợ'),
        if (!workspace.accounts.any(
          (row) =>
              [
                AccountKind.payable,
                AccountKind.receivable,
              ].contains(kind(row)) &&
              (book == null || row['book_id'] == book),
        ))
          const Panel(child: Text('Chưa có công nợ.')),
        for (final account in workspace.accounts.where(
          (row) =>
              [
                AccountKind.payable,
                AccountKind.receivable,
              ].contains(kind(row)) &&
              (book == null || row['book_id'] == book),
        ))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Panel(
              child: FutureBuilder(
                future: store.debtActivity(rowId(account), kind(account)),
                builder: (context, snapshot) {
                  final (principal, paid) = snapshot.data ?? (0, 0);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rowName(account),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      _Measure('Đã thanh toán gốc', paid),
                      _Measure('Gốc ghi nhận', principal),
                      if (!hidden && principal > 0)
                        LinearProgressIndicator(
                          value: (paid / principal).clamp(0, 1),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

void netWorthHistory(BuildContext context, String month) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HistoryPage(
          until: nextMonth(month),
          report: ReportEntries.netWorth,
        ),
      ),
    );

int _projectedFlow(Workspace workspace, int days) {
  final from = shiftDate(today, 1);
  final until = shiftDate(today, days);
  final sourceKinds = {
    for (final account in workspace.accounts) rowId(account): kind(account),
  };
  return workspace.recurring
      .where((rule) => rule['enabled'] != false)
      .fold<int>(
        0,
        (sum, rule) =>
            sum +
            expectedMoneyFlow(rule, source: sourceKinds[rule['source']]) *
                occurrenceDates(rule, from, until).length,
      );
}

Future<(int, int)> _monthlyComparison(
  MoneyStore store,
  String? book,
  String month,
) async {
  final start = DateTime.parse(monthStart(month));
  final previous = DateTime(
    start.year,
    start.month - 1,
    1,
  ).toIso8601String().substring(0, 10);
  final old = FinancialSummary(
    await store.totals(book: book, from: previous, until: monthStart(month)),
  );
  final current = FinancialSummary(
    await store.totals(
      book: book,
      from: monthStart(month),
      until: nextMonth(month),
    ),
  );
  return (current.income - old.income, current.expense - old.expense);
}

class _Measure extends StatelessWidget {
  const _Measure(this.name, this.amount);
  final String name;
  final int amount;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(child: Text(name)),
        Flexible(child: AmountText(amount)),
      ],
    ),
  );
}

typedef Installment = ({String date, int principal, int interest});

List<Installment> installmentPlan({
  required String firstDue,
  required int principal,
  required int periods,
  required int basisPoints,
  required String method,
}) {
  if (!validDate(firstDue) ||
      principal <= 0 ||
      periods <= 0 ||
      periods > 600 ||
      basisPoints < 0) {
    return [];
  }
  final base = principal ~/ periods;
  final remainder = principal % periods;
  var remaining = principal;
  final rows = <Installment>[];
  for (var i = 0; i < periods; i++) {
    final principalDue = base + (i < remainder ? 1 : 0);
    final interestBase = switch (method) {
      'Dư nợ ban đầu' => principal,
      'Dư nợ giảm dần' => remaining,
      _ => 0,
    };
    final interest =
        ((BigInt.from(interestBase) * BigInt.from(basisPoints) +
                    BigInt.from(60000)) ~/
                BigInt.from(120000))
            .toInt();
    rows.add((
      date: occurrenceDate(firstDue, 'month', i),
      principal: principalDue,
      interest: interest,
    ));
    remaining -= principalDue;
  }
  return rows;
}

class DebtSchedule extends StatelessWidget {
  const DebtSchedule({
    super.key,
    required this.account,
    required this.detail,
    required this.store,
  });
  final DataRowMap account, detail;
  final MoneyStore store;

  @override
  Widget build(BuildContext context) {
    final accountType = kind(account);
    if (![AccountKind.payable, AccountKind.receivable].contains(accountType)) {
      return const SizedBox.shrink();
    }
    return FutureBuilder(
      future: store.debtActivity(rowId(account), accountType),
      builder: (context, snapshot) {
        if (snapshot.data == null) return const SizedBox.shrink();
        final (principal, paid) = snapshot.data!;
        final schedule = installmentPlan(
          firstDue: detail['due'] as String? ?? '',
          principal: principal,
          periods: detail['installments'] as int? ?? 0,
          basisPoints: detail['interest_bp'] as int? ?? 0,
          method: detail['method'] as String? ?? '',
        );
        var left = paid;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Measure('Gốc ghi nhận', principal),
            _Measure('Gốc đã thanh toán', paid),
            if (schedule.isNotEmpty) const SectionLabel('Lịch trả dự kiến'),
            for (final entry in schedule)
              Builder(
                builder: (context) {
                  final applied = left.clamp(0, entry.principal);
                  left -= applied;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(entry.date),
                    subtitle: applied >= entry.principal
                        ? const Text('Đã thanh toán gốc')
                        : const Text('Gốc còn lại và lãi dự kiến'),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        AmountText(entry.principal - applied),
                        if (applied < entry.principal)
                          AmountText(entry.interest),
                      ],
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
  }
}

class FundingFlow extends ConsumerWidget {
  const FundingFlow({super.key, required this.book, required this.period});
  final String? book;
  final String period;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    children: [
      const SectionLabel('Dòng tiền theo nguồn'),
      FutureBuilder(
        future: ref
            .watch(storeProvider)
            .fundingFlows(
              book: book,
              from: monthStart(period),
              until: nextMonth(period),
            ),
        builder: (context, snapshot) {
          final accounts = snapshot.data ?? [];
          if (accounts.isEmpty) {
            return const Panel(child: Text('Chưa có dòng tiền trong kỳ.'));
          }
          return Panel(
            child: Column(
              children: [
                for (final account in accounts)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(rowName(account)),
                    subtitle: Row(
                      children: [
                        const Text('Vào '),
                        Expanded(child: AmountText(account['incoming'] as int)),
                        const Text('Ra '),
                        Expanded(child: AmountText(account['outgoing'] as int)),
                      ],
                    ),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => HistoryPage(
                          category: rowId(account),
                          from: monthStart(period),
                          until: nextMonth(period),
                          report: ReportEntries.fundingFlow,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ],
  );
}

class CardInstallmentList extends StatelessWidget {
  const CardInstallmentList({
    super.key,
    required this.card,
    required this.store,
  });
  final String card;
  final MoneyStore store;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: store.cardPurchasesOnInstallment(card),
    builder: (context, snapshot) {
      final purchases = snapshot.data ?? [];
      if (purchases.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel('Các khoản trả góp thẻ'),
          for (final purchase in purchases)
            _CardInstallmentPurchase(purchase: purchase),
        ],
      );
    },
  );
}

class _CardInstallmentPurchase extends StatelessWidget {
  const _CardInstallmentPurchase({required this.purchase});
  final DataRowMap purchase;

  @override
  Widget build(BuildContext context) {
    final input = jsonDecode(purchase['input'] as String) as DataRowMap;
    final plan = cardInstallmentFromJson(input['cardPlan']);
    if (plan == null) return const SizedBox.shrink();
    final schedule = installmentPlan(
      firstDue: plan.firstDue,
      principal: purchase['amount'] as int,
      periods: plan.periods,
      basisPoints: plan.annualBasisPoints,
      method: 'Dư nợ giảm dần',
    );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(
        (purchase['note'] as String).isEmpty
            ? 'Mua ngày ${purchase['business_date']}'
            : purchase['note'] as String,
      ),
      subtitle: Text('${plan.periods} kỳ · Từ ${plan.firstDue}'),
      children: [
        for (final entry in schedule)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(entry.date),
            subtitle: const Text('Gốc và lãi dự kiến'),
            trailing: AmountText(entry.principal + entry.interest),
          ),
      ],
    );
  }
}
