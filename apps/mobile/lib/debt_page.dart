import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'debt.dart';
import 'finance.dart';
import 'insights.dart';
import 'main.dart';
import 'store.dart';

String debtDateLabel(String date) => validBusinessDate(date)
    ? DateFormat('dd/MM/yyyy').format(loanDay(date))
    : 'Chưa chọn';

final _decimal = NumberFormat.decimalPattern('vi_VN');
int? _dong(String value) => int.tryParse(value.replaceAll('.', ''));
String _rateLabel(int bp) => NumberFormat('0.##', 'vi_VN').format(bp / 100);
int? _basisPoints(String value) {
  final match = RegExp(r'^(\d{1,4})(?:[.,](\d{1,2}))?$')
      .firstMatch(value.trim());
  if (match == null) return null;
  final bp =
      int.parse(match[1]!) * 100 + int.parse((match[2] ?? '').padRight(2, '0'));
  return bp <= 100000 ? bp : null;
}

int _balance(DataRowMap account) =>
    (account['balance'] as int) * (kind(account).isCredit ? -1 : 1);

Future<void> _push(BuildContext context, Widget page) => Navigator.of(
  context,
  rootNavigator: true,
).push(MaterialPageRoute<void>(builder: (_) => page));

Future<String?> _pickDate(BuildContext context, String date) async {
  final initial = validBusinessDate(date) ? loanDay(date) : loanDay(today);
  final picked = await showDatePicker(
    context: context,
    initialDate: DateTime(initial.year, initial.month, initial.day),
    firstDate: DateTime(1900),
    lastDate: DateTime(2200),
  );
  return picked == null ? null : loanDate(picked);
}

class _DateField extends StatelessWidget {
  const _DateField(
    this.label,
    this.date,
    this.onChanged, {
    this.optional = false,
  });
  final String label, date;
  final ValueChanged<String> onChanged;
  final bool optional;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.event_outlined),
    title: Text(label),
    subtitle: Text(debtDateLabel(date)),
    trailing: optional && date.isNotEmpty
        ? IconButton(
            onPressed: () => onChanged(''),
            tooltip: 'Bỏ ngày',
            icon: const Icon(Icons.close),
          )
        : null,
    onTap: () async {
      final selected = await _pickDate(context, date);
      if (selected != null && context.mounted) onChanged(selected);
    },
  );
}

class _DebtAmountField extends StatelessWidget {
  const _DebtAmountField(
    this.label,
    this.controller, {
    super.key,
    this.onChanged,
  });
  final String label;
  final TextEditingController controller;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: const [_DebtMoneyFormatter()],
      decoration: InputDecoration(labelText: label, suffixText: '₫'),
      onChanged: (_) => onChanged?.call(),
      validator: (value) {
        final parsed = _dong(value ?? '');
        return parsed != null && parsed >= 0 && parsed <= maxPosting
            ? null
            : 'Nhập số tiền hợp lệ.';
      },
    ),
  );
}

class _DebtMoneyFormatter extends TextInputFormatter {
  const _DebtMoneyFormatter();
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) return newValue;
    if (!RegExp(r'^[\d.]+$').hasMatch(newValue.text)) return oldValue;
    final amount = _dong(newValue.text);
    if (amount == null || amount > maxPosting) return oldValue;
    final text = _decimal.format(amount);
    final remaining = newValue.text
        .substring(
          newValue.selection.extentOffset.clamp(0, newValue.text.length),
        )
        .replaceAll('.', '')
        .length;
    var offset = text.length;
    var digits = remaining;
    while (offset > 0 && digits > 0) {
      if (text[--offset] != '.') digits--;
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}

class _MoneyLine extends StatelessWidget {
  const _MoneyLine(this.label, this.amount);
  final String label;
  final int amount;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 8),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: AmountText(
              amount,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    ),
  );
}

class DebtsPage extends ConsumerWidget {
  const DebtsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => WorkspaceView(
    builder: (context, workspace) {
      final book = ref.watch(activeBookProvider);
      final store = ref.watch(storeProvider);
      final accounts = workspace.accounts
          .where(
            (account) =>
                kind(account).isDebt &&
                (book == null || account['book_id'] == book),
          )
          .toList();
      final details = {for (final row in workspace.details) rowId(row): row};
      final payable = accounts
          .where((row) => kind(row).isCredit)
          .fold(0, (sum, row) => sum + _balance(row));
      final receivable = accounts
          .where((row) => !kind(row).isCredit)
          .fold(0, (sum, row) => sum + _balance(row));
      return FutureBuilder(
        future: Future.wait([
          for (final row in accounts)
            store
                .debtPeriods(
                  rowId(row),
                  today,
                  details: details[rowId(row)] ?? {},
                )
                .then(
                  (periods) => MapEntry(
                    rowId(row),
                    periods.where((period) => period.remaining > 0).firstOrNull,
                  ),
                ),
        ]),
        builder: (context, snapshot) {
          final next = {
            for (final entry
                in snapshot.data ?? <MapEntry<String, LoanPeriod?>>[])
              entry.key: ?entry.value,
          };
          next.removeWhere((id, _) => !accounts.any((row) => rowId(row) == id));
          final overdue = next.values.where((p) => p.overdue(today)).length;
          final soon = next.values
              .where(
                (p) =>
                    !p.overdue(today) &&
                    loanDay(p.due).difference(loanDay(today)).inDays <= 7,
              )
              .length;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                spacing: 8,
                children: [
                  BookFilter(workspace.books),
                  FilledButton.icon(
                    onPressed: () => workspace.books.isEmpty
                        ? createBook(context, ref)
                        : _push(
                            context,
                            DebtForm(
                              books: workspace.books,
                              selectedBook: book,
                            ),
                          ),
                    icon: const Icon(Icons.add),
                    label: Text(
                      workspace.books.isEmpty ? 'Tạo sổ' : 'Thêm công nợ',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final payableTotal = _DebtTotal(
                          'Tổng phải trả',
                          payable,
                          Theme.of(context).colorScheme.error,
                        );
                        final receivableTotal = _DebtTotal(
                          'Tổng phải thu',
                          receivable,
                          Theme.of(context).colorScheme.primary,
                        );
                        if (constraints.maxWidth < 420 ||
                            MediaQuery.textScalerOf(context).scale(16) > 20) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              payableTotal,
                              const Divider(height: 24),
                              receivableTotal,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: payableTotal),
                            const SizedBox(width: 18),
                            Expanded(child: receivableTotal),
                          ],
                        );
                      },
                    ),
                    if (snapshot.hasData)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text('$soon sắp đến hạn · $overdue quá hạn'),
                      ),
                    if (snapshot.hasError)
                      const Text('Không đọc được lịch thanh toán.'),
                  ],
                ),
              ),
              if (accounts.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 14),
                  child: Panel(
                    child: Column(
                      children: [
                        Icon(Icons.handshake_outlined, size: 32),
                        SizedBox(height: 12),
                        Text('Chưa có công nợ trong sổ này.'),
                      ],
                    ),
                  ),
                ),
              for (final type in [
                AccountKind.payable,
                AccountKind.receivable,
                AccountKind.card,
              ])
                if (accounts.any((row) => kind(row) == type)) ...[
                  SectionLabel(type.label),
                  for (final row in accounts.where((row) => kind(row) == type))
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: LedgerIcon(
                        type == AccountKind.card
                            ? Icons.credit_card
                            : Icons.account_balance_outlined,
                        tint: type.isCredit
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.primary,
                      ),
                      title: Text(rowName(row)),
                      subtitle: Text(
                        [
                          row['book_name'],
                          if (next[rowId(row)] case final period?)
                            '${debtDateLabel(period.due)} · ${period.overdue(today) ? 'Quá hạn' : period.status(today)}'
                          else if (_balance(row) == 0)
                            'Đã tất toán',
                          if (row['archived'] == 1) 'Đã lưu trữ',
                        ].join(' · '),
                      ),
                      trailing: AmountText(
                        _balance(row),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: type.isCredit
                              ? Theme.of(context).colorScheme.error
                              : Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      onTap: () => openDebt(context, rowId(row)),
                    ),
                ],
            ],
          );
        },
      );
    },
  );
}

class _DebtTotal extends StatelessWidget {
  const _DebtTotal(this.label, this.value, this.color);
  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      AmountText(
        value,
        style: Theme.of(context).textTheme.headlineSmall
            ?.copyWith(fontWeight: FontWeight.w800, color: color),
      ),
    ],
  );
}

void openDebt(BuildContext context, String account) =>
    _push(context, DebtDetail(account: account));

class DebtDetail extends ConsumerStatefulWidget {
  const DebtDetail({super.key, required this.account});
  final String account;
  @override
  ConsumerState<DebtDetail> createState() => _DebtDetailState();
}

class _DebtDetailState extends ConsumerState<DebtDetail> {
  bool audit = false;
  final scroll = ScrollController();

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<
    ({
      DataRowMap details,
      int opening,
      (int, int) activity,
      List<DataRowMap> entries,
      List<LoanPeriod> periods,
    })
  >
  load(MoneyStore store, DataRowMap row) => store.transaction(() async {
    final id = widget.account;
    final details = await store.debtDetails(id);
    return (
      details: details,
      opening: await store.debtOpeningAmount(id),
      activity: await store.debtActivity(id, kind(row)),
      entries: await store.debtHistory(id, audit: audit),
      periods: await store.debtPeriods(rowId(row), today, details: details),
    );
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Chi tiết công nợ')),
    body: WorkspaceView(
      builder: (context, workspace) {
        final row = workspace.accounts
            .where((row) => rowId(row) == widget.account)
            .firstOrNull;
        if (row == null) {
          return const Center(child: Text('Khoản nợ không còn trong sổ.'));
        }
        final store = ref.watch(storeProvider);
        final type = kind(row);
        final card = type == AccountKind.card;
        return FutureBuilder(
          future: load(store, row),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(
                child: Text('Không đọc được chi tiết khoản nợ.'),
              );
            }
            final data = snapshot.data;
            if (data == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final details = data.details;
            final terms = details['loan'] == null
                ? null
                : LoanTerms.fromJson(details['loan'] as DataRowMap);
            final balance = _balance(row);
            final (totalPrincipal, paidPrincipal) = data.activity;
            final paidInterest = data.entries
                .where(
                  (entry) =>
                      entry['revision'] == 1 &&
                      entry['reversal_of'] == null &&
                      [
                        'borrowingInterest',
                        'lendingInterest',
                      ].contains(entry['operation']),
                )
                .fold(0, (total, entry) => total + (entry['amount'] as int));
            final firstOpen = data.periods
                .where((period) => period.remaining > 0)
                .firstOrNull;
            final nextInterest = data.periods
                .where((period) => period.interestLeft > 0)
                .firstOrNull;
            final due = details['due'] as String? ?? '';
            final funding = workspace.accounts
                .where(
                  (entry) =>
                      entry['book_id'] == row['book_id'] &&
                      entry['archived'] == 0 &&
                      kind(entry).isMoney,
                )
                .toList();
            return ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                Text(
                  rowName(row),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text('${type.label} · ${row['book_name']}'),
                const SizedBox(height: 12),
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _DebtTotal(
                        'Dư nợ hiện tại',
                        balance,
                        type.isCredit
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(height: 8),
                      _MoneyLine('Gốc ban đầu', data.opening),
                      if (!card) ...[
                        if (totalPrincipal != data.opening)
                          _MoneyLine('Tổng gốc đã ghi nhận', totalPrincipal),
                        _MoneyLine('Gốc đã thanh toán', paidPrincipal),
                        _MoneyLine('Lãi đã thanh toán', paidInterest),
                        if (totalPrincipal > 0 &&
                            paidPrincipal >= 0 &&
                            paidPrincipal <= totalPrincipal &&
                            !ref.watch(privacyProvider))
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: LinearProgressIndicator(
                              value: paidPrincipal / totalPrincipal,
                              semanticsLabel: 'Tiến độ trả gốc',
                            ),
                          ),
                      ] else ...[
                        _MoneyLine(
                          'Hạn mức còn lại',
                          (details['limit'] as int? ?? 0) - balance,
                        ),
                        _MoneyLine(
                          'Dư nợ kỳ sao kê',
                          details['statement_balance'] as int? ?? 0,
                        ),
                        _MoneyLine(
                          'Thanh toán tối thiểu',
                          details['minimum'] as int? ?? 0,
                        ),
                        if (details['statement_day'] case final int day)
                          Text('Ngày sao kê ${day.toString().padLeft(2, '0')}'),
                      ],
                      if (due.isNotEmpty || terms != null) ...[
                        const SizedBox(height: 8),
                        const Divider(),
                        const SizedBox(height: 4),
                      ],
                      if (due.isNotEmpty) Text('Đáo hạn ${debtDateLabel(due)}'),
                      if (terms != null)
                        Text(
                          '${_rateLabel(terms.rateOn(today))}%/năm · ${terms.basis.label}',
                        ),
                      if (nextInterest != null) ...[
                        Text(
                          'Kỳ lãi còn phải trả · ${debtDateLabel(nextInterest.due)}',
                        ),
                        _MoneyLine('Lãi kỳ dự kiến', nextInterest.interestLeft),
                      ],
                      if (firstOpen != null && terms != null)
                        _MoneyLine(
                          'Còn phải thanh toán kỳ gần nhất',
                          firstOpen.remaining,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  runSpacing: 6,
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _push(
                        context,
                        DebtPaymentPage(
                          account: row,
                          funding: funding,
                          period: firstOpen,
                        ),
                      ),
                      icon: const Icon(Icons.payments_outlined),
                      label: Text(
                        card
                            ? 'Thanh toán thẻ'
                            : type.isCredit
                            ? 'Thanh toán nợ'
                            : 'Thu hồi nợ',
                      ),
                    ),
                    if (!card)
                      OutlinedButton(
                        onPressed: () => context.push(
                          '/entry?type=${type.isCredit ? 'borrow' : 'lend'}&counterpart=${rowId(row)}',
                        ),
                        child: Text(
                          type.isCredit ? 'Vay thêm' : 'Cho vay thêm',
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await _push(
                          context,
                          DebtForm(
                            books: workspace.books,
                            account: row,
                            original: data.opening,
                            details: details,
                          ),
                        );
                        if (mounted && scroll.hasClients) scroll.jumpTo(0);
                      },
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Chỉnh sửa'),
                    ),
                    if (!card && (balance > 0 || firstOpen != null))
                      PopupMenuButton<String>(
                        tooltip: 'Đáo hạn',
                        onSelected: (action) {
                          switch (action) {
                            case 'extend':
                              _push(
                                context,
                                DebtForm(
                                  books: workspace.books,
                                  account: row,
                                  original: data.opening,
                                  details: details,
                                  extend: true,
                                ),
                              );
                            case 'settle' || 'renew':
                              _push(
                                context,
                                DebtPaymentPage(
                                  account: row,
                                  funding: funding,
                                  period: data.periods
                                      .where((p) => p.due == due)
                                      .firstOrNull,
                                  settle: true,
                                  settlementInterest: data.periods
                                      .where(
                                        (p) =>
                                            p.due.compareTo(today) <= 0 ||
                                            p.due == due,
                                      )
                                      .fold<int>(
                                        0,
                                        (sum, p) => sum + p.interestLeft,
                                      ),
                                  renew: action == 'renew',
                                ),
                              );
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'settle',
                            child: Text('Tất toán'),
                          ),
                          if (terms != null && balance > 0)
                            const PopupMenuItem(
                              value: 'extend',
                              child: Text('Gia hạn khoản vay'),
                            ),
                          if (balance > 0)
                            const PopupMenuItem(
                              value: 'renew',
                              child: Text('Tất toán và vay lại'),
                            ),
                        ],
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 12,
                          ),
                          child: Text('Đáo hạn'),
                        ),
                      ),
                  ],
                ),
                if (details['note'] case final String note when note.isNotEmpty)
                  Text(note),
                if (details['replaces_debt'] case final String old)
                  TextButton(
                    onPressed: () => openDebt(context, old),
                    child: const Text('Xem khoản vay trước'),
                  ),
                if (card) CardInstallmentList(card: rowId(row), store: store),
                if (!card &&
                    terms == null &&
                    (details['installments'] as int? ?? 0) > 0)
                  DebtSchedule(account: row, detail: details, store: store),
                if (terms != null) ...[
                  const SectionLabel('Lịch thanh toán'),
                  for (final period in data.periods)
                    ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                      childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                      leading: Icon(
                        period.overdue(today)
                            ? Icons.event_busy_outlined
                            : Icons.event_available_outlined,
                        size: 20,
                        color: period.overdue(today)
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.primary,
                      ),
                      title: Text(debtDateLabel(period.due)),
                      subtitle: _MoneyLine(
                        period.status(today),
                        period.remaining,
                      ),
                      children: [
                        _MoneyLine('Gốc dự kiến', period.principal),
                        _MoneyLine('Lãi kỳ', period.interest),
                        _MoneyLine('Tổng cần thanh toán', period.total),
                        _MoneyLine(
                          'Đã thanh toán',
                          period.paid.principal + period.paid.interest,
                        ),
                        _MoneyLine('Còn lại', period.remaining),
                        OutlinedButton(
                          onPressed: () => _push(
                            context,
                            DebtPaymentPage(
                              account: row,
                              funding: funding,
                              period: period,
                            ),
                          ),
                          child: Text(
                            period.remaining == 0
                                ? 'Cập nhật lãi kỳ'
                                : 'Ghi thanh toán kỳ',
                          ),
                        ),
                      ],
                    ),
                ],
                SectionLabel(
                  audit ? 'Nhật ký bút toán' : 'Lịch sử giao dịch',
                  action: TextButton(
                    onPressed: () => setState(() => audit = !audit),
                    child: Text(audit ? 'Xem hiệu lực' : 'Xem nhật ký'),
                  ),
                ),
                if (data.entries.isEmpty) const Text('Chưa có giao dịch.'),
                for (final entry in data.entries)
                  _DebtHistoryTile(entry: entry),
              ],
            );
          },
        );
      },
    ),
  );
}

class _DebtHistoryTile extends ConsumerWidget {
  const _DebtHistoryTile({required this.entry});
  final DataRowMap entry;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final operation = Operation.values.byName(entry['operation'] as String);
    final active = entry['revision'] == 1 && entry['reversal_of'] == null;
    final metadata = jsonDecode(entry['input'] as String) as DataRowMap;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(operation.label),
      subtitle: Text(
        [
          debtDateLabel(entry['business_date'] as String),
          if (metadata['debtDue'] case final String due)
            'Kỳ ${debtDateLabel(due)}',
          if (entry['reversal_of'] != null)
            'Bút toán đảo'
          else if (!active)
            'Đã sửa hoặc hủy',
          if (entry['note'] case final String note when note.isNotEmpty) note,
        ].join(' · '),
      ),
      trailing: AmountText(entry['amount'] as int),
      onTap: () => active && operation != Operation.opening
          ? _push(context, _DebtRevisionPage(entry: entry))
          : showTransaction(context, ref, entry),
    );
  }
}

class _DebtRevisionPage extends ConsumerStatefulWidget {
  const _DebtRevisionPage({required this.entry});
  final DataRowMap entry;
  @override
  ConsumerState<_DebtRevisionPage> createState() => _DebtRevisionPageState();
}

class _DebtRevisionPageState extends ConsumerState<_DebtRevisionPage> {
  final form = GlobalKey<FormState>();
  late final amount = TextEditingController(
    text: _decimal.format(widget.entry['amount']),
  );
  late final note = TextEditingController(text: widget.entry['note'] as String);
  late String date = widget.entry['business_date'] as String;
  bool saving = false;
  String? error;

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> submit({bool cancel = false}) async {
    if (saving || (!cancel && !form.currentState!.validate())) return;
    if (cancel &&
        !await _confirm(
          context,
          'Hủy giao dịch?',
          'MoneyFlow sẽ ghi bút toán đảo và giữ lịch sử.',
        )) {
      return;
    }
    if (!mounted || saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await ref
          .read(storeProvider)
          .revise(
            rowId(widget.entry),
            amount: cancel ? null : _dong(amount.text),
            date: date,
            note: note.text.trim(),
          );
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (mounted) {
        setState(() {
          saving = false;
          error = _error(failure);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => _DebtEditor(
    title: 'Sửa giao dịch công nợ',
    form: form,
    saving: saving,
    error: error,
    save: () => submit(),
    children: [
      _DebtAmountField('Số tiền', amount),
      _DateField('Ngày ghi sổ', date, (value) => setState(() => date = value)),
      TextFormField(
        controller: note,
        maxLength: 2000,
        decoration: const InputDecoration(labelText: 'Ghi chú'),
      ),
      TextButton(
        onPressed: saving ? null : () => submit(cancel: true),
        child: const Text('Hủy giao dịch'),
      ),
    ],
  );
}

String _error(Object failure) => switch (failure) {
  StateError(:final message) => message,
  ArgumentError(:final message) => message.toString(),
  _ => 'Không lưu được thay đổi. Hãy thử lại.',
};

Future<bool> _confirm(
  BuildContext context,
  String title,
  String message,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Quay lại'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xác nhận'),
          ),
        ],
      ),
    ) ==
    true;

class _DebtEditor extends StatelessWidget {
  const _DebtEditor({
    required this.title,
    required this.form,
    required this.saving,
    required this.error,
    required this.save,
    required this.children,
    this.action = 'Lưu',
  });
  final String title, action;
  final GlobalKey<FormState> form;
  final bool saving;
  final String? error;
  final VoidCallback save;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ReadingPane(
      child: Column(
        children: [
          Expanded(
            child: Form(
              key: form,
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: children,
              ),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('debt-save'),
                onPressed: saving ? null : save,
                child: Text(saving ? 'Đang lưu…' : action),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class DebtForm extends ConsumerStatefulWidget {
  const DebtForm({
    super.key,
    required this.books,
    this.selectedBook,
    this.account,
    this.original = 0,
    this.details = const {},
    this.extend = false,
  });
  final List<DataRowMap> books;
  final String? selectedBook;
  final DataRowMap? account;
  final int original;
  final DataRowMap details;
  final bool extend;
  @override
  ConsumerState<DebtForm> createState() => _DebtFormState();
}

class _DebtFormState extends ConsumerState<DebtForm> {
  final form = GlobalKey<FormState>();
  late final prior = widget.details['loan'] == null
      ? null
      : LoanTerms.fromJson(widget.details['loan'] as DataRowMap);
  late final name = TextEditingController(
    text: widget.account?['name'] as String? ?? '',
  );
  late final opening = _moneyController(widget.original);
  late final note = TextEditingController(
    text: widget.details['note'] as String? ?? '',
  );
  late final limit = _moneyController(widget.details['limit'] as int? ?? 0);
  late final statement = _moneyController(
    widget.details['statement_balance'] as int? ?? 0,
  );
  late final minimum = _moneyController(widget.details['minimum'] as int? ?? 0);
  late final rate = TextEditingController(
    text: _rateLabel(prior?.bp ?? widget.details['interest_bp'] as int? ?? 0),
  );
  late final periodInterest = _moneyController(prior?.periodInterest ?? 0);
  late String book =
      widget.account?['book_id'] as String? ??
      widget.selectedBook ??
      rowId(widget.books.first);
  late AccountKind type = widget.account == null
      ? AccountKind.payable
      : kind(widget.account!);
  late LoanMode mode = prior?.mode ?? LoanMode.flexible;
  late LoanBasis basis = prior?.basis ?? LoanBasis.periodic;
  late bool flat = prior?.flat ?? false;
  late bool infer = !widget.extend && prior?.periodInterest != null;
  late bool archived = widget.account?['archived'] == 1;
  late int months = prior?.months ?? 1;
  late int statementDay = widget.details['statement_day'] as int? ?? 1;
  late String start = widget.extend ? prior!.maturity : prior?.start ?? today;
  late String firstDue = widget.extend ? '' : prior?.firstDue ?? '';
  late String due = widget.extend
      ? ''
      : widget.details['due'] as String? ?? prior?.maturity ?? '';
  late List<LoanRate> rates = widget.extend ? [] : [...?prior?.rates];
  late List<String> customDates = widget.extend ? [] : [...?prior?.customDates];
  late List<int> interestNotices = _notices(
    widget.details['interest_notices'],
    [1, 3, 7],
  );
  late List<int> maturityNotices = _notices(
    widget.details['maturity_notices'],
    [7, 15, 30],
  );
  bool saving = false;
  String? error;

  bool get scheduled => type != AccountKind.card && mode != LoanMode.flexible;

  String? get scheduleDateError {
    if (!scheduled) return null;
    if (!validBusinessDate(due)) return 'Chọn ngày đáo hạn.';
    if (due.compareTo(start) <= 0) {
      return 'Ngày đáo hạn phải sau ngày bắt đầu tính lãi.';
    }
    if (!validBusinessDate(firstDue)) {
      return 'Chọn ngày thanh toán đầu tiên.';
    }
    if (firstDue.compareTo(start) <= 0) {
      return 'Ngày thanh toán đầu tiên phải sau ngày bắt đầu tính lãi.';
    }
    if (firstDue.compareTo(due) > 0) {
      return 'Ngày thanh toán đầu tiên không được sau ngày đáo hạn.';
    }
    return null;
  }

  @override
  void dispose() {
    for (final controller in [
      name,
      opening,
      note,
      limit,
      statement,
      minimum,
      rate,
      periodInterest,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  int? get inferredRate {
    if (!infer) return null;
    final amount = _dong(opening.text);
    final interest = _dong(periodInterest.text);
    if (amount == null || interest == null) return null;
    try {
      return inferLoanRate(
        principal: amount,
        interest: interest,
        months: months,
        basis: basis,
        days: validBusinessDate(firstDue)
            ? loanDay(firstDue).difference(loanDay(start)).inDays
            : null,
      );
    } on ArgumentError {
      return null;
    }
  }

  LoanTerms buildTerms() => LoanTerms(
    mode: mode,
    start: start,
    firstDue: firstDue,
    maturity: due,
    months: months,
    anchor: validBusinessDate(firstDue) ? loanDay(firstDue).day : 1,
    basis: basis,
    flat: flat,
    bp:
        (infer ? inferredRate : _basisPoints(rate.text)) ??
        (throw ArgumentError(
          'Cần biết gốc, tiền lãi riêng và số ngày hợp lệ.',
        )),
    periodInterest: infer ? _dong(periodInterest.text) : null,
    rates: rates,
    customDates: customDates,
  );

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final store = ref.read(storeProvider);
      final dateError = scheduleDateError;
      if (dateError != null) throw ArgumentError(dateError);
      final terms = scheduled ? buildTerms() : null;
      final currentDates = terms?.dueDates();
      final locked = <String, dynamic>{
        ...?widget.details['locked_periods'] as DataRowMap?,
      };
      if (!widget.extend && prior != null) {
        final oldDates = prior!.dueDates();
        if (currentDates == null ||
            oldDates.any(
              (day) => day.compareTo(today) <= 0 && !currentDates.contains(day),
            )) {
          throw StateError(
            'Giữ các kỳ đã đến hạn. Dùng Gia hạn để mở điều khoản mới.',
          );
        }
        final history = await store.debtHistory(rowId(widget.account!));
        if (history.any((entry) {
          final due =
              (jsonDecode(entry['input'] as String) as DataRowMap)['debtDue'];
          return due != null &&
              oldDates.contains(due) &&
              !currentDates.contains(due);
        })) {
          throw StateError('Giữ ngày của những kỳ đã có giao dịch.');
        }
        if (widget.account != null) {
          for (final period in await store.debtPeriods(
            rowId(widget.account!),
            today,
          )) {
            if (oldDates.contains(period.due) &&
                (period.paid.principal > 0 || period.paid.interest > 0)) {
              locked.putIfAbsent(
                period.due,
                () => {
                  'principal': period.principal,
                  'interest': period.interest,
                },
              );
            }
          }
        }
      }
      if (widget.extend) {
        if (terms == null) {
          throw ArgumentError('Cần điều khoản cho kỳ gia hạn.');
        }
        if (!mounted) return;
        if (!await _confirm(
          context,
          'Gia hạn khoản vay?',
          'Kỳ gia hạn bắt đầu vào ngày đáo hạn cũ. Điều khoản cũ và các giao dịch được giữ lại.',
        )) {
          if (mounted) setState(() => saving = false);
          return;
        }
        await store.extendDebt(rowId(widget.account!), terms);
      } else {
        final data = {
          'name': name.text.trim(),
          'due': due,
          'note': note.text.trim(),
          'limit': _dong(limit.text)!,
          'statement_day': statementDay,
          'minimum': _dong(minimum.text)!,
          'statement_balance': _dong(statement.text)!,
          'interest_bp':
              terms?.bp ?? widget.details['interest_bp'] as int? ?? 0,
          'installments': widget.details['installments'] as int? ?? 0,
          'method': widget.details['method'] as String? ?? '',
          'asset_type': widget.details['asset_type'] as String? ?? '',
          'quantity': widget.details['quantity'] as String? ?? '',
          ...widget.details,
          'interest_notices': interestNotices,
          'maturity_notices': maturityNotices,
        };
        data.addAll({
          'name': name.text.trim(),
          'due': due,
          'note': note.text.trim(),
          'limit': _dong(limit.text)!,
          'statement_day': statementDay,
          'minimum': _dong(minimum.text)!,
          'statement_balance': _dong(statement.text)!,
          if (terms != null) 'loan': terms.toJson(),
          if (locked.isNotEmpty) 'locked_periods': locked,
        });
        final amount = _dong(opening.text)!;
        if (widget.account == null) {
          final id = await store.addAccount(
            book,
            name.text.trim(),
            type,
            initial: amount,
            initialDate: start,
            details: data,
          );
          if (mounted) {
            Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(builder: (_) => DebtDetail(account: id)),
            );
          }
          return;
        }
        final row = widget.account!;
        await store.editAccount(
          rowId(row),
          name.text.trim(),
          initial: amount == widget.original ? null : amount,
          initialDate: start,
          archived: archived,
          position: row['position'] as int,
          color: row['color'] as String,
          icon: row['icon'] as String,
          details: data,
          debtEdit: true,
          expectedRevision: row['revision'] as int,
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (mounted) {
        setState(() {
          saving = false;
          error = _error(failure);
        });
      }
    }
  }

  void updateRates() {
    _push(
      context,
      _RateChangePage(
        defaultRate: _basisPoints(rate.text) ?? 0,
        onSave: (change) {
          if (!mounted) return;
          setState(
            () => rates = [
              ...rates.where((r) => r.effective != change.effective),
              change,
            ]..sort((a, b) => a.effective.compareTo(b.effective)),
          );
        },
      ),
    );
  }

  Widget notices(String label, List<int> selected, List<int> choices) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      Wrap(
        spacing: 8,
        children: [
          for (final days in choices)
            FilterChip(
              label: Text('Trước $days ngày'),
              selected: selected.contains(days),
              onSelected: (value) => setState(() {
                if (value) {
                  selected.add(days);
                } else {
                  selected.remove(days);
                }
              }),
            ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final hidden = ref.watch(privacyProvider);
    final estimate = inferredRate;
    return _DebtEditor(
      title: widget.extend
          ? 'Gia hạn khoản vay'
          : widget.account == null
          ? 'Thêm công nợ'
          : 'Chỉnh sửa công nợ',
      form: form,
      saving: saving,
      save: save,
      error: error,
      children: [
        if (widget.account == null) ...[
          if (widget.books.length > 1)
            SelectField(
              label: 'Sổ tài chính',
              value: book,
              options: [
                for (final row in widget.books) (rowId(row), rowName(row)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => book = value);
              },
            ),
          SelectField(
            label: 'Loại công nợ',
            value: type,
            options: [
              for (final type in [AccountKind.payable, AccountKind.receivable])
                (type, type.label),
            ],
            onChanged: (value) {
              if (value != null) setState(() => type = value);
            },
          ),
        ],
        if (!widget.extend) ...[
          TextFormField(
            controller: name,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Tên công nợ'),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Nhập tên công nợ.'
                : null,
          ),
          if (hidden && widget.account != null)
            const Text('Tắt ẩn số tiền để sửa gốc đầu kỳ.')
          else
            _DebtAmountField(
              'Số tiền đầu kỳ',
              opening,
              key: const ValueKey('debt-opening'),
              onChanged: () {
                if (infer) setState(() {});
              },
            ),
          if (widget.account != null) ...[
            const Text(
              'Sửa số tiền nhập sai lúc mở khoản nợ. Dùng Vay thêm hoặc Thanh toán để ghi dòng tiền.',
            ),
            const SizedBox(height: 14),
          ],
        ],
        if (type != AccountKind.card)
          SelectField<LoanMode>(
            label: 'Cách trả gốc',
            value: mode,
            options: [
              for (final option in LoanMode.values) (option, option.label),
            ],
            onChanged: widget.extend
                ? (_) {}
                : (value) {
                    if (value != null) setState(() => mode = value);
                  },
          ),
        if (!widget.extend && (widget.account == null || scheduled))
          _DateField(
            scheduled ? 'Bắt đầu tính lãi' : 'Ngày bắt đầu',
            start,
            (value) => setState(() => start = value),
          ),
        if (widget.extend) Text('Bắt đầu gia hạn · ${debtDateLabel(start)}'),
        _DateField(
          type == AccountKind.card ? 'Hạn thanh toán sao kê' : 'Ngày đáo hạn',
          due,
          (value) => setState(() => due = value),
          optional: !scheduled,
        ),
        if (scheduled) ...[
          _DateField(
            'Ngày thanh toán đầu tiên',
            firstDue,
            (value) => setState(() => firstDue = value),
          ),
          SelectField(
            label: 'Chu kỳ thanh toán',
            value: months,
            options: const [(1, 'Tháng'), (3, 'Quý'), (12, 'Năm')],
            onChanged: (value) {
              if (value != null) setState(() => months = value);
            },
          ),
          SelectField(
            label: 'Cách tính lãi',
            value: basis,
            options: [
              for (final option in LoanBasis.values) (option, option.label),
            ],
            onChanged: (value) {
              if (value != null) setState(() => basis = value);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ước tính lãi suất từ số tiền lãi đã biết'),
            value: infer,
            onChanged: (value) => setState(() {
              infer = value;
            }),
          ),
          if (infer) ...[
            _DebtAmountField(
              'Tiền lãi riêng của kỳ đầu',
              periodInterest,
              onChanged: () => setState(() {}),
            ),
            Text(
              estimate == null
                  ? 'Cần số gốc, phần lãi tách riêng với gốc và phí, cùng số ngày nếu tính theo ACT.'
                  : 'Lãi suất danh nghĩa ước tính ${_rateLabel(estimate)}%/năm',
            ),
          ] else
            TextFormField(
              controller: rate,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Lãi suất theo hợp đồng',
                suffixText: '%/năm',
              ),
              validator: (value) => _basisPoints(value ?? '') == null
                  ? 'Nhập từ 0 đến 1.000, tối đa 2 chữ số thập phân.'
                  : null,
            ),
        ],
        if (type == AccountKind.card) ...[
          _DebtAmountField('Hạn mức thẻ', limit),
          _DebtAmountField('Dư nợ kỳ sao kê', statement),
          _DebtAmountField('Thanh toán tối thiểu', minimum),
          SelectField(
            label: 'Ngày chốt sao kê',
            value: statementDay,
            options: [for (var day = 1; day <= 31; day++) (day, '$day')],
            onChanged: (value) {
              if (value != null) setState(() => statementDay = value);
            },
          ),
        ],
        if (!widget.extend) ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: note,
            maxLength: 2000,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Ghi chú'),
          ),
        ],
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Thiết lập nâng cao'),
          children: [
            if (scheduled) ...[
              SelectField(
                label: 'Dư gốc dùng để tính lãi',
                value: flat,
                options: const [
                  (false, 'Dư nợ giảm dần'),
                  (true, 'Dư nợ ban đầu'),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => flat = value);
                },
              ),
              for (final day in customDates)
                ListTile(
                  title: Text(debtDateLabel(day)),
                  trailing: IconButton(
                    tooltip: 'Bỏ kỳ tùy chỉnh',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => customDates.remove(day)),
                  ),
                ),
              OutlinedButton(
                onPressed: basis == LoanBasis.periodic
                    ? null
                    : () async {
                        final day = await _pickDate(context, firstDue);
                        if (day != null && mounted) {
                          setState(
                            () =>
                                customDates = {...customDates, day}.toList()
                                  ..sort(),
                          );
                        }
                      },
                child: const Text('Thêm ngày trả tùy chỉnh (ACT)'),
              ),
              for (final entry in rates)
                ListTile(
                  title: Text('${_rateLabel(entry.bp)}%/năm'),
                  subtitle: Text('Từ ${debtDateLabel(entry.effective)}'),
                  trailing: IconButton(
                    tooltip: 'Bỏ thay đổi lãi suất',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => rates.remove(entry)),
                  ),
                ),
              OutlinedButton(
                onPressed: updateRates,
                child: const Text('Thêm lãi suất theo ngày hiệu lực'),
              ),
              if (!widget.extend)
                notices('Nhắc trả lãi', interestNotices, [1, 3, 7]),
            ],
            if (!widget.extend)
              notices('Nhắc đáo hạn', maturityNotices, [7, 15, 30]),
            if (widget.account != null && !widget.extend)
              SwitchListTile(
                title: const Text('Lưu trữ khoản nợ'),
                value: archived,
                onChanged: (value) => setState(() => archived = value),
              ),
          ],
        ),
      ],
    );
  }
}

List<int> _notices(Object? source, List<int> defaults) =>
    source is List ? source.cast<int>().toList() : [...defaults];

TextEditingController _moneyController(int value) =>
    TextEditingController(text: _decimal.format(value));

class _RateChangePage extends StatefulWidget {
  const _RateChangePage({required this.defaultRate, required this.onSave});
  final int defaultRate;
  final ValueChanged<LoanRate> onSave;
  @override
  State<_RateChangePage> createState() => _RateChangePageState();
}

class _RateChangePageState extends State<_RateChangePage> {
  final form = GlobalKey<FormState>();
  late final rate = TextEditingController(text: _rateLabel(widget.defaultRate));
  String effective = today;
  @override
  void dispose() {
    rate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _DebtEditor(
    title: 'Đổi lãi suất',
    form: form,
    saving: false,
    error: null,
    save: () {
      if (!form.currentState!.validate()) return;
      widget.onSave((effective: effective, bp: _basisPoints(rate.text)!));
      Navigator.pop(context);
    },
    children: [
      _DateField(
        'Ngày hiệu lực',
        effective,
        (value) => setState(() => effective = value),
      ),
      TextFormField(
        controller: rate,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(
          labelText: 'Lãi suất mới',
          suffixText: '%/năm',
        ),
        validator: (value) =>
            _basisPoints(value ?? '') == null ? 'Lãi suất không hợp lệ.' : null,
      ),
    ],
  );
}

class DebtPaymentPage extends ConsumerStatefulWidget {
  const DebtPaymentPage({
    super.key,
    required this.account,
    required this.funding,
    this.period,
    this.settle = false,
    this.renew = false,
    this.settlementInterest,
  });
  final DataRowMap account;
  final List<DataRowMap> funding;
  final LoanPeriod? period;
  final int? settlementInterest;
  final bool settle, renew;
  @override
  ConsumerState<DebtPaymentPage> createState() => _DebtPaymentPageState();
}

class _DebtPaymentPageState extends ConsumerState<DebtPaymentPage> {
  final form = GlobalKey<FormState>();
  late String? funding = widget.funding.firstOrNull?['id'] as String?;
  late final principal = _moneyController(
    widget.settle
        ? _balance(widget.account).clamp(0, maxPosting)
        : (widget.period?.principalLeft ?? 0).clamp(
            0,
            _balance(widget.account).clamp(0, maxPosting),
          ),
  );
  late final interest = _moneyController(
    widget.settlementInterest ?? widget.period?.interestLeft ?? 0,
  );
  late final actualInterest = _moneyController(widget.period?.interest ?? 0);
  late final newPrincipal = _moneyController(
    _balance(widget.account).clamp(0, maxPosting),
  );
  late final name = TextEditingController(text: rowName(widget.account));
  String date = today;
  bool overrideInterest = false, saving = false;
  String? error;

  @override
  void dispose() {
    for (final c in [principal, interest, actualInterest, newPrincipal, name]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    if (funding == null) {
      setState(() => error = 'Tạo nguồn tiền trong cùng sổ để ghi thanh toán.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final confirmed = await _confirm(
        context,
        widget.renew ? 'Tất toán và mở khoản vay mới?' : 'Xác nhận ghi nhận?',
        widget.renew
            ? 'Tiền tất toán và tiền vay mới sẽ được ghi theo số tiền bạn nhập.'
            : 'Kiểm tra ngày, nguồn tiền và các phần gốc, lãi trước khi ghi sổ.',
      );
      if (!mounted) return;
      if (!confirmed) {
        setState(() => saving = false);
        return;
      }
      final store = ref.read(storeProvider);
      final id = rowId(widget.account);
      if (widget.renew) {
        await store.refinanceDebt(
          debt: id,
          funding: funding!,
          principal: _dong(principal.text)!,
          interest: _dong(interest.text)!,
          newPrincipal: _dong(newPrincipal.text)!,
          date: date,
          name: name.text.trim(),
          due: widget.period?.due,
          details: {
            'name': name.text.trim(),
            'due': '',
            'note': '',
            'limit': 0,
            'statement_day': 1,
            'minimum': 0,
            'statement_balance': 0,
            'interest_bp': 0,
            'installments': 0,
            'method': '',
            'asset_type': '',
            'quantity': '',
          },
        );
      } else {
        await store.recordDebtPayment(
          debt: id,
          funding: funding!,
          principal: _dong(principal.text)!,
          interest: kind(widget.account) == AccountKind.card
              ? 0
              : _dong(interest.text)!,
          date: date,
          due: widget.period?.due,
          settle: widget.settle,
          actualInterest: overrideInterest ? _dong(actualInterest.text) : null,
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (mounted) {
        setState(() {
          saving = false;
          error = _error(failure);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = kind(widget.account) == AccountKind.card;
    return _DebtEditor(
      title: widget.renew
          ? 'Tất toán và vay lại'
          : widget.settle
          ? 'Tất toán'
          : card
          ? 'Thanh toán thẻ'
          : 'Ghi thanh toán',
      form: form,
      saving: saving,
      save: save,
      error: error,
      action: 'Tiếp tục',
      children: [
        if (widget.period != null)
          Text('Kỳ ${debtDateLabel(widget.period!.due)}'),
        if (widget.funding.isEmpty)
          const Text('Sổ này chưa có nguồn tiền để thanh toán.')
        else
          SelectField(
            label: 'Nguồn tiền',
            value: funding,
            options: [
              for (final row in widget.funding) (rowId(row), rowName(row)),
            ],
            onChanged: (value) => setState(() => funding = value),
          ),
        _DateField(
          'Ngày thực trả',
          date,
          (value) => setState(() => date = value),
        ),
        _DebtAmountField('Gốc thực trả', principal),
        if (!card) _DebtAmountField('Lãi thực trả', interest),
        if (widget.period != null && !widget.renew) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Cập nhật tổng lãi thực tế của kỳ'),
            value: overrideInterest,
            onChanged: (value) => setState(() => overrideInterest = value),
          ),
          if (overrideInterest)
            _DebtAmountField('Tổng tiền lãi thực tế của kỳ', actualInterest),
        ],
        if (widget.renew) ...[
          TextFormField(
            controller: name,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Tên khoản vay mới'),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Nhập tên khoản vay mới.'
                : null,
          ),
          _DebtAmountField('Gốc vay mới', newPrincipal),
        ],
      ],
    );
  }
}

class DebtObligations extends ConsumerWidget {
  const DebtObligations({super.key, required this.workspace});
  final Workspace workspace;

  Future<
    ({
      int principal,
      int interest,
      int paid,
      int remaining,
      int overdue,
      int cash,
    })
  >
  load(MoneyStore store, String? book) async {
    var principal = 0,
        interest = 0,
        paid = 0,
        remaining = 0,
        overdue = 0,
        cash = 0;
    final month = today.substring(0, 7);
    final details = {for (final row in workspace.details) rowId(row): row};
    for (final row in workspace.accounts.where(
      (row) => book == null || row['book_id'] == book,
    )) {
      if ([
            AccountKind.cash,
            AccountKind.bank,
            AccountKind.wallet,
          ].contains(kind(row)) &&
          row['archived'] == 0) {
        cash += _balance(row);
      }
      if (!kind(row).isCredit || !kind(row).isDebt) continue;
      for (final period in await store.debtPeriods(
        rowId(row),
        today,
        details: details[rowId(row)] ?? {},
      )) {
        if (period.due.startsWith(month)) {
          principal += period.principal;
          interest += period.interest;
          paid += period.paid.principal + period.paid.interest;
          remaining += period.remaining;
        }
        if (period.due.compareTo(monthStart(month)) < 0) {
          overdue += period.remaining;
        }
      }
    }
    return (
      principal: principal,
      interest: interest,
      paid: paid,
      remaining: remaining,
      overdue: overdue,
      cash: cash,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => FutureBuilder(
    future: load(ref.watch(storeProvider), ref.watch(activeBookProvider)),
    builder: (context, snapshot) {
      final data = snapshot.data;
      if (snapshot.hasError) {
        return const Text('Không đọc được nghĩa vụ thanh toán.');
      }
      if (data == null || (data.remaining == 0 && data.overdue == 0)) {
        return const SizedBox.shrink();
      }
      return DashboardSection(
        key: const ValueKey('dashboard-due'),
        icon: Icons.event_note_outlined,
        title: 'Nghĩa vụ thanh toán tháng này',
        children: [
          Panel(
            child: Column(
              children: [
                _MoneyLine('Tổng nghĩa vụ', data.principal + data.interest),
                _MoneyLine('Gốc cần trả', data.principal),
                _MoneyLine('Lãi cần trả', data.interest),
                _MoneyLine('Đã thanh toán', data.paid),
                _MoneyLine('Còn phải thanh toán', data.remaining),
                if (data.overdue > 0)
                  _MoneyLine('Quá hạn từ tháng trước', data.overdue),
                const Divider(),
                _MoneyLine('Tiền mặt, ngân hàng và ví khả dụng', data.cash),
                _MoneyLine(
                  'Dự kiến còn lại sau thanh toán',
                  data.cash - data.remaining - data.overdue,
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
