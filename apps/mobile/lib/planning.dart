import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'finance.dart';
import 'main.dart';
import 'store.dart';

bool validDate(String date) =>
    RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) &&
    DateTime.tryParse(date)?.toIso8601String().substring(0, 10) == date;

String shiftDate(String date, int days) =>
    DateTime.parse('${date}T00:00:00Z')
        .add(Duration(days: days))
        .toIso8601String()
        .substring(0, 10);

String occurrenceDate(String start, String frequency, int index) {
  final date = DateTime.parse('${start}T00:00:00Z');
  if (frequency == 'day' || frequency == 'week') {
    return shiftDate(start, frequency == 'day' ? index : index * 7);
  }
  final months = switch (frequency) {
    'quarter' => 3,
    'year' => 12,
    _ => 1,
  };
  final end = DateTime.utc(date.year, date.month + months * index + 1, 0);
  return DateTime.utc(
    end.year,
    end.month,
    math.min(date.day, end.day),
  ).toIso8601String().substring(0, 10);
}

Iterable<String> occurrenceDates(
  DataRowMap rule,
  String from,
  String until,
) sync* {
  final start = rule['start'] as String;
  if (start.compareTo(until) > 0) return;
  final frequency = rule['frequency'] as String;
  final a = DateTime.parse('${start}T00:00:00Z');
  final b = DateTime.parse('${from}T00:00:00Z');
  final months = (b.year - a.year) * 12 + b.month - a.month;
  final index = switch (frequency) {
    'day' => b.difference(a).inDays,
    'week' => b.difference(a).inDays ~/ 7,
    'quarter' => months ~/ 3,
    'year' => months ~/ 12,
    _ => months,
  };
  for (var i = math.max(0, index); ; i++) {
    final date = occurrenceDate(start, frequency, i);
    if (date.compareTo(until) > 0) break;
    if (date.compareTo(from) >= 0) yield date;
  }
}

Future<int> generateDue(MoneyStore store, {required String through}) async {
  final rules = await store.items('recurring');
  var total = 0;
  for (final row in rules) {
    if (row['automatic'] != true || row['enabled'] == false) continue;
    final operation = Operation.values.byName(row['operation'] as String);
    final from = row['automatic_from'] as String? ?? row['start'] as String;
    for (final date in occurrenceDates(row, from, through).take(10000)) {
      final occurrence = ids.v5(rowId(row), date);
      final written = await store.recordOccurrence(
        operation,
        row['amount'] as int,
        row['source'] as String,
        counterpart: row['counterpart'] as String?,
        date: date,
        occurrence: occurrence,
        note: rowName(row),
        category: row['category'] as String? ?? 'Khác',
      );
      if (written) total++;
    }
  }
  return total;
}

String nextDue(DataRowMap rule) =>
    occurrenceDates(rule, today, shiftDate(today, 370)).firstOrNull ?? '';

int expectedMoneyFlow(DataRowMap rule, {AccountKind? source}) {
  final operation = Operation.values.byName(rule['operation'] as String);
  if (source == AccountKind.card &&
      (operation == Operation.expense || operation == Operation.refund)) {
    return 0;
  }
  return switch (operation) {
    Operation.income ||
    Operation.borrow ||
    Operation.collect ||
    Operation.lendingInterest ||
    Operation.refund => rule['amount'] as int,
    Operation.expense ||
    Operation.repay ||
    Operation.borrowingInterest ||
    Operation.lend ||
    Operation.payCard => -(rule['amount'] as int),
    _ => 0,
  };
}

const areaNames = {
  'budget': 'Ngân sách',
  'saving': 'Mục tiêu tiết kiệm',
  'asset': 'Tài sản',
  'recurring': 'Lịch tài chính',
};

class PlanningPage extends ConsumerWidget {
  const PlanningPage({super.key, required this.area});
  final String area;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(areaNames[area] ?? 'Kế hoạch')),
    body: WorkspaceView(
      builder: (context, workspace) {
        final store = ref.watch(storeProvider);
        final book = ref.watch(activeBookProvider);
        final period = today.substring(0, 7);
        final assets = workspace.accounts
            .where(
              (row) =>
                  kind(row) == AccountKind.asset &&
                  (book == null || row['book_id'] == book),
            )
            .toList();
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: BookFilter(workspace.books),
                  ),
                ),
                FilledButton.icon(
                  onPressed: () {
                    if (workspace.books.isEmpty) {
                      createBook(context, ref);
                    } else if (area == 'asset') {
                      editAccountDialog(context, ref, workspace, assets: true);
                    } else {
                      editPlan(context, ref, workspace, area);
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: Text(
                    workspace.books.isEmpty
                        ? 'Tạo sổ'
                        : area == 'asset'
                        ? 'Thêm tài sản'
                        : 'Thêm',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (area == 'budget')
              BudgetList(
                items: workspace.budgets,
                period: period,
                onTap: (row) =>
                    editPlan(context, ref, workspace, area, prior: row),
              ),
            if (area == 'asset') ...[
              if (assets.isNotEmpty) ...[
                BalanceCover(
                  label: 'Giá trị tài sản',
                  amount: FinancialSummary(workspace.totals).assets,
                  icon: Icons.diamond_outlined,
                ),
                const SectionLabel('Danh sách tài sản'),
              ],
              if (!assets.any((a) => a['archived'] == 0))
                const Panel(child: Text('Chưa có tài sản.')),
              if (assets.any((a) => a['archived'] == 0))
                Panel(
                  child: Column(
                    children: [
                      for (final asset in assets.where(
                        (a) => a['archived'] == 0,
                      ))
                        AccountTile(
                          asset,
                          showBook: workspace.books.length > 1,
                          menu: accountMenu(context, ref, workspace, asset),
                          onTap: () =>
                              showAccount(context, ref, workspace, asset),
                        ),
                    ],
                  ),
                ),
              if (assets.any((a) => a['archived'] == 1))
                ExpansionTile(
                  title: const Text('Tài sản đã ẩn'),
                  children: [
                    for (final asset in assets.where((a) => a['archived'] == 1))
                      AccountTile(
                        asset,
                        menu: accountMenu(context, ref, workspace, asset),
                        onTap: () =>
                            showAccount(context, ref, workspace, asset),
                      ),
                  ],
                ),
            ],
            if (area == 'saving')
              FutureBuilder(
                future: store.items(area, book),
                builder: (context, snap) {
                  final goals = snap.data ?? [];
                  if (goals.isEmpty) {
                    return const Panel(
                      child: Text('Chưa có mục tiêu tiết kiệm.'),
                    );
                  }
                  return Column(
                    children: [
                      for (final goal in goals)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _SavingPanel(
                            goal: goal,
                            accounts: workspace.accounts,
                            onEdit: () => editPlan(
                              context,
                              ref,
                              workspace,
                              area,
                              prior: goal,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            if (area == 'recurring') ...[
              DueList(
                items: [
                  ...workspace.recurring,
                  ...outstandingDueDetails(
                    workspace.accounts,
                    workspace.details,
                  ),
                ],
                limit: 20,
              ),
              const SectionLabel('Lịch định kỳ'),
              if (workspace.recurring.isEmpty)
                const Panel(child: Text('Chưa có lịch định kỳ.')),
              for (final rule in workspace.recurring)
                ListTile(
                  title: Text(rowName(rule)),
                  subtitle: Text(
                    rule['enabled'] == false
                        ? 'Đã tạm dừng'
                        : rule['automatic'] == true
                        ? 'Tự động ghi'
                        : 'Chỉ nhắc nhở',
                  ),
                  trailing: AmountText(rule['amount'] as int),
                  onTap: () =>
                      editPlan(context, ref, workspace, area, prior: rule),
                ),
            ],
          ],
        );
      },
    ),
  );
}

class _SavingPanel extends ConsumerWidget {
  const _SavingPanel({
    required this.goal,
    required this.accounts,
    required this.onEdit,
  });
  final DataRowMap goal;
  final List<DataRowMap> accounts;
  final VoidCallback onEdit;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = goal['target'] as int;
    final account = accounts
        .where((row) => row['id'] == goal['source'])
        .firstOrNull;
    final saved = account?['balance'] as int? ?? (goal['saved'] as int? ?? 0);
    return Panel(
      child: InkWell(
        onTap: onEdit,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(rowName(goal), style: Theme.of(context).textTheme.titleMedium),
            if ((goal['due'] as String).isNotEmpty)
              Text('Hạn · ${goal['due']}'),
            if (account != null) Text('Nguồn liên kết · ${rowName(account)}'),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [AmountText(saved), AmountText(target)],
            ),
            const SizedBox(height: 8),
            if (!ref.watch(privacyProvider))
              LinearProgressIndicator(value: (saved / target).clamp(0, 1)),
          ],
        ),
      ),
    );
  }
}

class BudgetList extends ConsumerWidget {
  const BudgetList({
    super.key,
    required this.items,
    required this.period,
    this.onTap,
  });
  final List<DataRowMap> items;
  final String period;
  final ValueChanged<DataRowMap>? onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = items
        .where(
          (r) =>
              r['monthly'] == true ||
              (r['start'] as String).compareTo(nextMonth(period)) < 0 &&
                  (r['end'] as String).compareTo(monthStart(period)) >= 0,
        )
        .toList();
    if (rows.isEmpty) {
      return const Panel(child: Text('Chưa thiết lập ngân sách cho kỳ này.'));
    }
    final store = ref.watch(storeProvider);
    return Column(
      children: [
        for (final item in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FutureBuilder(
              future: _budgetData(store, item, period),
              builder: (context, snap) {
                final cap = item['target'] as int;
                final (spent, prior) = snap.data ?? (0, 0);
                final color = spent > cap
                    ? Theme.of(context).colorScheme.error
                    : spent * 5 >= cap * 4
                    ? (Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xffffd28c)
                          : const Color(0xff885600))
                    : Theme.of(context).colorScheme.primary;
                return Panel(
                  child: InkWell(
                    onTap: onTap == null ? null : () => onTap!(item),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rowName(item),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 7),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                spent > cap ? 'Vượt ngân sách' : 'Còn được chi',
                                style: TextStyle(color: color),
                              ),
                            ),
                            AmountText((cap - spent).abs()),
                          ],
                        ),
                        if (!ref.watch(privacyProvider)) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: (spent / cap).clamp(0, 1),
                            color: color,
                          ),
                          const SizedBox(height: 6),
                        ],
                        Row(
                          children: [
                            const Expanded(child: Text('Chi kỳ trước')),
                            AmountText(prior),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

Future<(int, int)> _budgetData(
  MoneyStore store,
  DataRowMap item,
  String month,
) async {
  final monthly = item['monthly'] == true;
  final from = monthly ? monthStart(month) : item['start'] as String;
  final until = monthly
      ? nextMonth(month)
      : shiftDate(item['end'] as String, 1);
  final a = DateTime.parse(from);
  final b = DateTime.parse(until);
  final previous = monthly
      ? DateTime(a.year, a.month - 1, 1).toIso8601String().substring(0, 10)
      : shiftDate(from, -b.difference(a).inDays);
  final category = item['category'] as String? ?? '';
  Future<int> value(String start, String end) async {
    final rows = await store.totals(
      book: item['book_id'] as String,
      from: start,
      until: end,
    );
    return rows
        .where(
          (r) =>
              r['kind'] == 'expense' &&
              (category.isEmpty || r['name'] == category),
        )
        .fold<int>(0, (sum, r) => sum + (r['amount'] as int));
  }

  return (await value(from, until), await value(previous, from));
}

List<DataRowMap> outstandingDueDetails(
  Iterable<DataRowMap> accounts,
  Iterable<DataRowMap> details,
) {
  final outstanding = <String>{
    for (final account in accounts)
      if (account['archived'] == 0 &&
          switch (kind(account)) {
            AccountKind.receivable => (account['balance'] as int) > 0,
            AccountKind.payable ||
            AccountKind.card => (account['balance'] as int) < 0,
            _ => false,
          })
        rowId(account),
  };
  return details
      .where((detail) => outstanding.contains(rowId(detail)))
      .toList();
}

class DueList extends StatelessWidget {
  const DueList({super.key, required this.items, this.limit = 4});
  final List<DataRowMap> items;
  final int limit;
  @override
  Widget build(BuildContext context) {
    final due =
        <(String, String)>[
            for (final item in items.where((r) => r['enabled'] != false))
              (
                rowName(item),
                item['type'] == 'recurring'
                    ? nextDue(item)
                    : (item['due'] as String? ?? ''),
              ),
          ].where((e) => e.$2.isNotEmpty && e.$2.compareTo(today) >= 0).toList()
          ..sort((a, b) => a.$2.compareTo(b.$2));
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      child: due.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(9),
              child: Text('Chưa có khoản sắp đến hạn.'),
            )
          : Column(
              children: [
                for (final (name, date) in due.take(limit))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: const Icon(Icons.event_outlined),
                    title: Text(name),
                    trailing: Text(date),
                  ),
              ],
            ),
    );
  }
}

Future<void> editPlan(
  BuildContext context,
  WidgetRef ref,
  Workspace workspace,
  String type, {
  DataRowMap? prior,
}) async {
  final store = ref.read(storeProvider);
  final selectedBook = ref.read(activeBookProvider);
  var book =
      prior?['book_id'] as String? ??
      selectedBook ??
      rowId(workspace.books.first);
  var name = prior?['name'] as String? ?? '';
  var target = (prior?['target'] ?? prior?['amount'] ?? 0) as int;
  var saved = prior?['saved'] as int? ?? 0;
  var category = prior?['category'] as String? ?? '';
  var due = prior?['due'] as String? ?? '';
  var start = prior?['start'] as String? ?? today;
  var end = prior?['end'] as String? ?? today;
  var monthly = prior?['monthly'] != false;
  var automatic = prior?['automatic'] == true;
  var enabled = prior?['enabled'] != false;
  var frequency = prior?['frequency'] as String? ?? 'month';
  var operation = Operation.values.byName(
    prior?['operation'] as String? ?? 'expense',
  );
  String? source = prior?['source'] as String?;
  String? counterpart = prior?['counterpart'] as String?;
  var notice = prior?['notice_days'] as int? ?? 1;
  bool saving = false;
  String? error;
  await showDialog<void>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, set) {
        final accounts = workspace.accounts.where(
          (r) => r['book_id'] == book && r['archived'] == 0,
        );
        final sources = accounts
            .where(
              (r) => type == 'saving'
                  ? kind(r).isMoney
                  : sourceMatches(operation, kind(r)),
            )
            .toList();
        final others = accounts
            .where(
              (r) =>
                  r['id'] != source && counterpartMatches(operation, kind(r)),
            )
            .toList();
        return AlertDialog(
          title: Text(areaNames[type]!),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (prior == null && workspace.books.length > 1)
                  SelectField<String>(
                    label: 'Sổ tài chính',
                    value: book,
                    options: [
                      for (final b in workspace.books) (rowId(b), rowName(b)),
                    ],
                    onChanged: (v) => set(() {
                      book = v!;
                      source = null;
                      counterpart = null;
                    }),
                  ),
                PaddedField(
                  label: 'Tên',
                  initial: name,
                  onChanged: (v) => name = v.trim(),
                ),
                PaddedField(
                  label: 'Số tiền (₫)',
                  initial: target == 0 ? '' : '$target',
                  numeric: true,
                  onChanged: (v) => target = int.tryParse(v) ?? 0,
                ),
                if (type == 'budget') ...[
                  PaddedField(
                    label: 'Danh mục (trống = tất cả)',
                    initial: category,
                    onChanged: (v) => category = v.trim(),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Lặp theo tháng'),
                    value: monthly,
                    onChanged: (v) => set(() => monthly = v),
                  ),
                  if (!monthly) ...[
                    PaddedField(
                      label: 'Từ ngày (yyyy-MM-dd)',
                      initial: start,
                      onChanged: (v) => start = v,
                    ),
                    PaddedField(
                      label: 'Đến ngày (yyyy-MM-dd)',
                      initial: end,
                      onChanged: (v) => end = v,
                    ),
                  ],
                ],
                if (type == 'saving') ...[
                  PaddedField(
                    label: 'Hạn (yyyy-MM-dd)',
                    initial: due,
                    onChanged: (v) => due = v,
                  ),
                  SelectField<String>(
                    label: 'Nguồn liên kết',
                    value: source ?? '',
                    options: [
                      const ('', 'Theo dõi thủ công'),
                      for (final a in sources) (rowId(a), rowName(a)),
                    ],
                    onChanged: (v) => set(() => source = v == '' ? null : v),
                  ),
                  if (source == null)
                    PaddedField(
                      label: 'Đã tích lũy',
                      initial: '$saved',
                      numeric: true,
                      onChanged: (v) => saved = int.tryParse(v) ?? 0,
                    ),
                ],
                if (type == 'recurring') ...[
                  PaddedField(
                    label: 'Ngày bắt đầu (yyyy-MM-dd)',
                    initial: start,
                    onChanged: (v) => start = v,
                  ),
                  SelectField<String>(
                    label: 'Chu kỳ',
                    value: frequency,
                    options: const [
                      ('day', 'Ngày'),
                      ('week', 'Tuần'),
                      ('month', 'Tháng'),
                      ('quarter', 'Quý'),
                      ('year', 'Năm'),
                    ],
                    onChanged: (v) => set(() => frequency = v!),
                  ),
                  SelectField<Operation>(
                    label: 'Nghiệp vụ',
                    value: operation,
                    options: [
                      for (final o in [
                        Operation.expense,
                        Operation.income,
                        Operation.repay,
                        Operation.borrowingInterest,
                        Operation.payCard,
                        Operation.collect,
                      ])
                        (o, o.label),
                    ],
                    onChanged: (v) => set(() {
                      operation = v!;
                      source = null;
                      counterpart = null;
                    }),
                  ),
                  if (usesCategory(operation))
                    PaddedField(
                      label: 'Danh mục',
                      initial: category,
                      onChanged: (v) => category = v.trim(),
                    ),
                  SelectField<String>(
                    label: 'Nguồn tiền',
                    value: source,
                    options: [for (final a in sources) (rowId(a), rowName(a))],
                    onChanged: (v) => set(() => source = v),
                  ),
                  if (AccountKind.values.any(
                    (k) => counterpartMatches(operation, k),
                  ))
                    SelectField<String>(
                      label: 'Tài khoản đối ứng',
                      value: counterpart,
                      options: [for (final a in others) (rowId(a), rowName(a))],
                      onChanged: (v) => set(() => counterpart = v),
                    ),
                  PaddedField(
                    label: 'Nhắc trước (ngày)',
                    initial: '$notice',
                    numeric: true,
                    onChanged: (v) => notice = int.tryParse(v) ?? 0,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tự động ghi giao dịch'),
                    value: automatic,
                    onChanged: (v) => set(() => automatic = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Đang hoạt động'),
                    value: enabled,
                    onChanged: (v) => set(() => enabled = v),
                  ),
                ],
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialog),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (name.isEmpty ||
                          target <= 0 ||
                          target > maxPosting ||
                          !validDate(start) ||
                          (type == 'budget' &&
                              !monthly &&
                              (!validDate(end) || end.compareTo(start) < 0)) ||
                          (type == 'saving' &&
                              due.isNotEmpty &&
                              !validDate(due)) ||
                          (type == 'recurring' &&
                              (notice < 0 ||
                                  notice > 90 ||
                                  (automatic &&
                                      (source == null ||
                                          (AccountKind.values.any(
                                                (k) => counterpartMatches(
                                                  operation,
                                                  k,
                                                ),
                                              ) &&
                                              counterpart == null)))))) {
                        set(
                          () => error = 'Kiểm tra tên, số tiền, ngày và tài khoản liên kết.',
                        );
                        return;
                      }
                      set(() => saving = true);
                      try {
                        await store.saveItem(type, book, {
                          'name': name,
                          'target': target,
                          'amount': target,
                          'start': start,
                          'end': end,
                          'due': due,
                          'monthly': monthly,
                          'saved': saved,
                          'category': category,
                          'source': source,
                          'counterpart': counterpart,
                          'frequency': frequency,
                          'operation': operation.name,
                          'automatic': automatic,
                          'enabled': enabled,
                          'notice_days': notice,
                          'automatic_from': prior?['automatic'] == true
                              ? (prior?['automatic_from'] ?? today)
                              : today,
                        }, id: prior == null ? null : rowId(prior));
                        if (dialog.mounted) Navigator.pop(dialog);
                      } catch (_) {
                        if (dialog.mounted) {
                          set(() {
                            saving = false;
                            error = 'Không thể lưu kế hoạch.';
                          });
                        }
                      }
                    },
              child: const Text('Lưu'),
            ),
          ],
        );
      },
    ),
  );
}
