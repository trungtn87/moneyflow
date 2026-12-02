const maxPosting = 100000000000000;
const vietnamOffset = Duration(hours: 7);

String businessDate(DateTime instant) =>
    instant.toUtc().add(vietnamOffset).toIso8601String().substring(0, 10);

bool validBusinessDate(String date) =>
    RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) &&
    DateTime.tryParse(date)?.toIso8601String().substring(0, 10) == date;

enum AccountKind {
  cash('Tiền mặt'),
  bank('Ngân hàng'),
  wallet('Ví điện tử'),
  savings('Tiết kiệm'),
  investment('Đầu tư'),
  custom('Nguồn tiền khác'),
  card('Thẻ tín dụng'),
  receivable('Khoản phải thu'),
  payable('Khoản phải trả'),
  asset('Tài sản'),
  income('Thu nhập'),
  expense('Chi phí'),
  equity('Vốn');

  const AccountKind(this.label);
  final String label;

  bool get isMoney => index <= custom.index;
  bool get isDebt => this == card || this == payable || this == receivable;
  bool get isFunding => isMoney || this == card;
  bool get isCredit =>
      this == card || this == payable || this == income || this == equity;
}

enum ReportEntries { income, expense, netWorth, fundingFlow }

enum Operation {
  expense('Chi tiêu'),
  income('Thu nhập'),
  transfer('Chuyển tiền'),
  borrow('Vay tiền'),
  repay('Trả nợ gốc'),
  borrowingInterest('Trả lãi vay'),
  lend('Cho vay'),
  collect('Thu hồi khoản cho vay'),
  lendingInterest('Nhận lãi cho vay'),
  refund('Hoàn tiền'),
  adjustment('Điều chỉnh số dư'),
  payCard('Thanh toán thẻ'),
  buyAsset('Mua tài sản'),
  sellAsset('Bán tài sản'),
  revalue('Định giá tài sản'),
  opening('Số dư đầu kỳ');

  const Operation(this.label);
  final String label;
}

typedef Posting = ({String accountId, int debit, int credit});
typedef LedgerAccount = ({String id, String bookId, AccountKind kind});
typedef Allocation = ({LedgerAccount account, int amount});

List<Posting> makePostings({
  required Operation operation,
  required int amount,
  required LedgerAccount first,
  required LedgerAccount second,
  List<Allocation> splits = const [],
  Allocation? fee,
  LedgerAccount? feeSource,
  int? carryingValue,
  LedgerAccount? gainLoss,
}) {
  if (amount <= 0 || amount > maxPosting || first.id == second.id) {
    throw ArgumentError('Số tiền hoặc tài khoản không hợp lệ.');
  }
  final a = first.kind;
  final b = second.kind;
  final valid = switch (operation) {
    Operation.expense => a == AccountKind.expense && b.isFunding,
    Operation.income => a.isMoney && b == AccountKind.income,
    Operation.transfer => a.isMoney && b.isMoney,
    Operation.borrow => a.isMoney && b == AccountKind.payable,
    Operation.repay => a == AccountKind.payable && b.isMoney,
    Operation.borrowingInterest => a == AccountKind.expense && b.isMoney,
    Operation.lend => a == AccountKind.receivable && b.isMoney,
    Operation.collect => a.isMoney && b == AccountKind.receivable,
    Operation.lendingInterest => a.isMoney && b == AccountKind.income,
    Operation.refund => a.isFunding && b == AccountKind.expense,
    Operation.payCard => a == AccountKind.card && b.isMoney,
    Operation.buyAsset => a == AccountKind.asset && b.isMoney,
    Operation.sellAsset => a.isMoney && b == AccountKind.asset,
    Operation.revalue =>
      (a == AccountKind.asset && b == AccountKind.equity) ||
          (a == AccountKind.equity && b == AccountKind.asset),
    Operation.opening || Operation.adjustment =>
      (a == AccountKind.equity && (b.isFunding || b == AccountKind.payable)) ||
          (b == AccountKind.equity &&
              (a.isFunding ||
                  a == AccountKind.receivable ||
                  a == AccountKind.asset)),
  };
  if (!valid ||
      (operation != Operation.transfer && first.bookId != second.bookId)) {
    throw ArgumentError('Tài khoản không phù hợp với nghiệp vụ.');
  }

  final splitOnDebit = operation == Operation.expense;
  final splitOnCredit = operation == Operation.income;
  final splitAccount = splitOnDebit ? first : second;
  if (splits.isNotEmpty &&
      ((!splitOnDebit && !splitOnCredit) ||
          splits.any(
            (split) =>
                split.amount <= 0 ||
                split.account.kind != splitAccount.kind ||
                split.account.bookId != splitAccount.bookId,
          ) ||
          splits.fold<int>(0, (sum, split) => sum + split.amount) != amount)) {
    throw ArgumentError('Phân bổ danh mục phải bằng tổng số tiền.');
  }
  if (fee != null &&
      (operation != Operation.transfer ||
          fee.amount <= 0 ||
          fee.amount > maxPosting ||
          fee.account.kind != AccountKind.expense ||
          fee.account.bookId != second.bookId ||
          feeSource?.id != second.id)) {
    throw ArgumentError('Phí chuyển tiền không hợp lệ.');
  }
  final cost = carryingValue ?? amount;
  final difference = amount - cost;
  if (carryingValue != null &&
      (operation != Operation.sellAsset ||
          cost <= 0 ||
          cost > maxPosting ||
          (difference != 0 &&
              (gainLoss?.bookId != first.bookId ||
                  gainLoss?.kind !=
                      (difference > 0
                          ? AccountKind.income
                          : AccountKind.expense))))) {
    throw ArgumentError('Giá vốn hoặc tài khoản lãi lỗ không hợp lệ.');
  }
  final entries = <Posting>[
    if (splits.isNotEmpty && splitOnDebit)
      for (final split in splits)
        (accountId: split.account.id, debit: split.amount, credit: 0)
    else
      (accountId: first.id, debit: amount, credit: 0),
    if (splits.isNotEmpty && splitOnCredit)
      for (final split in splits)
        (accountId: split.account.id, debit: 0, credit: split.amount)
    else
      (accountId: second.id, debit: 0, credit: cost),
    if (fee != null) ...[
      (accountId: fee.account.id, debit: fee.amount, credit: 0),
      (accountId: second.id, debit: 0, credit: fee.amount),
    ],
    if (difference != 0)
      (
        accountId: gainLoss!.id,
        debit: difference < 0 ? -difference : 0,
        credit: difference > 0 ? difference : 0,
      ),
  ];
  if (entries.fold<int>(0, (sum, p) => sum + p.debit - p.credit) != 0) {
    throw StateError('Bút toán không cân bằng.');
  }
  return entries;
}

class FinancialSummary {
  int money = 0,
      assets = 0,
      receivable = 0,
      payable = 0,
      cards = 0,
      income = 0,
      expense = 0;

  FinancialSummary(Iterable<Map<String, dynamic>> rows) {
    for (final row in rows) {
      final kind = AccountKind.values.byName(row['kind'] as String);
      final amount = row['amount'] as int;
      if (kind.isMoney) {
        money += amount;
      } else {
        switch (kind) {
          case AccountKind.asset:
            assets += amount;
          case AccountKind.receivable:
            receivable += amount;
          case AccountKind.payable:
            payable -= amount;
          case AccountKind.card:
            cards -= amount;
          case AccountKind.income:
            income -= amount;
          case AccountKind.expense:
            expense += amount;
          default:
            break;
        }
      }
    }
  }

  int get liabilities => payable + cards;
  int get netWorth => money + assets + receivable - liabilities;
}

typedef CardInstallment = ({
  int periods,
  String firstDue,
  int annualBasisPoints,
});

CardInstallment? cardInstallmentFromJson(Object? data) {
  if (data is! Map<String, dynamic>) return null;
  final periods = data['periods'];
  final firstDue = data['firstDue'];
  final annualBasisPoints = data['annualBasisPoints'];
  if (periods is! int || firstDue is! String || annualBasisPoints is! int) {
    return null;
  }
  return (
    periods: periods,
    firstDue: firstDue,
    annualBasisPoints: annualBasisPoints,
  );
}

const assetUnitScale = 100000000;

int parseAssetUnits(String quantity) {
  final text = quantity.trim();
  if (text.isEmpty) return 0;
  final parts = text.replaceAll(',', '.').split('.');
  if (!RegExp(r'^\d+(?:[.,]\d{1,8})?$').hasMatch(text)) {
    throw ArgumentError('Nhập số lượng với tối đa 8 chữ số thập phân.');
  }
  final whole = BigInt.parse(parts.first) * BigInt.from(assetUnitScale);
  final fraction = parts.length == 1
      ? BigInt.zero
      : BigInt.parse(parts.last.padRight(8, '0'));
  final units = whole + fraction;
  if (units > BigInt.from(maxPosting)) {
    throw ArgumentError('Số lượng vượt giới hạn ghi sổ.');
  }
  return units.toInt();
}

String formatAssetUnits(int units) {
  final value = units.abs();
  final fraction = (value % assetUnitScale)
      .toString()
      .padLeft(8, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return '${units < 0 ? '-' : ''}${value ~/ assetUnitScale}${fraction.isEmpty ? '' : ',$fraction'}';
}
