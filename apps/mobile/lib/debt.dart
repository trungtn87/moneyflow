import 'finance.dart';

enum LoanMode {
  flexible('Trả gốc linh hoạt'),
  interestOnly('Trả lãi định kỳ, gốc cuối kỳ'),
  installment('Trả góp gốc đều');

  const LoanMode(this.label);
  final String label;
}

enum LoanBasis {
  periodic('Theo kỳ'),
  act365('ACT/365'),
  act360('ACT/360');

  const LoanBasis(this.label);
  final String label;
}

DateTime loanDay(String date) => DateTime.parse('${date}T00:00:00Z');
String loanDate(DateTime date) => date.toIso8601String().substring(0, 10);

DateTime anchoredLoanDay(DateTime date, int months, int anchor) {
  final last = DateTime.utc(date.year, date.month + months + 1, 0);
  return DateTime.utc(last.year, last.month, anchor.clamp(1, last.day));
}

BigInt _rounded(BigInt numerator, BigInt denominator) =>
    (numerator + denominator ~/ BigInt.two) ~/ denominator;

int inferLoanRate({
  required int principal,
  required int interest,
  required int months,
  required LoanBasis basis,
  int? days,
}) {
  if (principal <= 0 ||
      principal > maxPosting ||
      interest < 0 ||
      interest > maxPosting ||
      ![1, 3, 12].contains(months) ||
      (basis != LoanBasis.periodic && (days == null || days <= 0))) {
    throw ArgumentError('Cần biết gốc, tiền lãi riêng và số ngày hợp lệ.');
  }
  final multiplier = switch (basis) {
    LoanBasis.periodic => 12,
    LoanBasis.act365 => 365,
    LoanBasis.act360 => 360,
  };
  final duration = basis == LoanBasis.periodic ? months : days!;
  final bp = _rounded(
    BigInt.from(interest) * BigInt.from(10000 * multiplier),
    BigInt.from(principal) * BigInt.from(duration),
  );
  if (bp > BigInt.from(100000)) {
    throw ArgumentError('Lãi suất vượt 1.000%/năm.');
  }
  return bp.toInt();
}

typedef LoanRate = ({String effective, int bp});
typedef LoanMovement = ({String date, int principal});
typedef LoanPayment = ({int principal, int interest});

class LoanTerms {
  const LoanTerms({
    required this.mode,
    required this.start,
    required this.firstDue,
    required this.maturity,
    required this.months,
    required this.anchor,
    required this.basis,
    required this.flat,
    required this.bp,
    this.periodInterest,
    this.rates = const [],
    this.customDates = const [],
  });

  final LoanMode mode;
  final String start, firstDue, maturity;
  final int months, anchor, bp;
  final LoanBasis basis;
  final bool flat;
  final int? periodInterest;
  final List<LoanRate> rates;
  final List<String> customDates;

  factory LoanTerms.fromJson(Map<String, dynamic> json) => LoanTerms(
    mode: LoanMode.values.byName(json['mode'] as String),
    start: json['start'] as String,
    firstDue: json['first_due'] as String,
    maturity: json['maturity'] as String,
    months: json['months'] as int,
    anchor: json['anchor'] as int,
    basis: LoanBasis.values.byName(json['basis'] as String),
    flat: json['flat'] as bool,
    bp: json['bp'] as int,
    periodInterest: json['period_interest'] as int?,
    rates: [
      for (final rate in json['rates'] as List)
        (effective: rate['effective'] as String, bp: rate['bp'] as int),
    ],
    customDates: (json['custom_dates'] as List).cast<String>(),
  );

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'start': start,
    'first_due': firstDue,
    'maturity': maturity,
    'months': months,
    'anchor': anchor,
    'basis': basis.name,
    'flat': flat,
    'bp': bp,
    'period_interest': periodInterest,
    'rates': [
      for (final rate in rates) {'effective': rate.effective, 'bp': rate.bp},
    ],
    'custom_dates': customDates,
  };

  int rateOn(String date) {
    final applicable =
        rates.where((rate) => rate.effective.compareTo(date) <= 0).toList()
          ..sort((a, b) => a.effective.compareTo(b.effective));
    return applicable.lastOrNull?.bp ?? bp;
  }

  List<String> dueDates() {
    if (![
          start,
          firstDue,
          maturity,
          ...customDates,
          ...rates.map((r) => r.effective),
        ].every(validBusinessDate) ||
        start.compareTo(firstDue) >= 0 ||
        firstDue.compareTo(maturity) > 0 ||
        ![1, 3, 12].contains(months) ||
        anchor < 1 ||
        anchor > 31 ||
        bp < 0 ||
        bp > 100000 ||
        rates.length > 100 ||
        rates.map((rate) => rate.effective).toSet().length != rates.length ||
        rates.any((rate) => rate.bp < 0 || rate.bp > 100000) ||
        (periodInterest != null &&
            (periodInterest! < 0 || periodInterest! > maxPosting)) ||
        customDates.any(
          (day) => day.compareTo(firstDue) < 0 || day.compareTo(maturity) > 0,
        ) ||
        (customDates.isNotEmpty && basis == LoanBasis.periodic)) {
      throw ArgumentError('Kiểm tra ngày, kỳ và lãi suất của hợp đồng.');
    }
    final dates = <String>{maturity};
    if (customDates.isNotEmpty) {
      dates.addAll([firstDue, ...customDates]);
    } else if (mode != LoanMode.flexible) {
      final first = loanDay(firstDue);
      for (var period = 0; period < 600; period++) {
        final day = period == 0
            ? firstDue
            : loanDate(anchoredLoanDay(first, period * months, anchor));
        if (day.compareTo(maturity) >= 0) break;
        dates.add(day);
      }
    }
    if (dates.length > 600) throw ArgumentError('Lịch vượt quá 600 kỳ.');
    return dates.toList()..sort();
  }
}

class LoanPeriod {
  const LoanPeriod(this.due, this.principal, this.interest, this.paid);
  final String due;
  final int principal, interest;
  final LoanPayment paid;
  int get principalLeft => (principal - paid.principal).clamp(0, maxPosting);
  int get interestLeft => (interest - paid.interest).clamp(0, maxPosting);
  int get remaining => principalLeft + interestLeft;
  int get total => principal + interest;
  bool overdue(String today) => remaining > 0 && due.compareTo(today) < 0;
  String status(String today) {
    if (remaining == 0) return 'Đã thanh toán';
    if (paid.principal + paid.interest > 0) {
      return overdue(today) ? 'Quá hạn · Đã trả một phần' : 'Đã trả một phần';
    }
    if (overdue(today)) return 'Quá hạn';
    if (due == today) return 'Đến hạn';
    return loanDay(due).difference(loanDay(today)).inDays <= 7
        ? 'Sắp đến hạn'
        : 'Dự kiến';
  }
}

List<LoanPeriod> loanSchedule(
  LoanTerms terms, {
  required int original,
  required List<LoanMovement> movements,
  required String today,
  Map<String, LoanPayment> payments = const {},
  Map<String, int> interestOverrides = const {},
  Map<String, ({int principal, int interest})> lockedPeriods = const {},
  int carriedArrears = 0,
  Map<String, int>? principalPaidByDue,
}) {
  final dates = terms.dueDates();
  final ledger = [...movements]..sort((a, b) => a.date.compareTo(b.date));
  final periods = <LoanPeriod>[];
  var from = loanDay(terms.start);
  var index = 0, actual = 0, projected = 0, arrears = carriedArrears;
  int balanceThrough(String day) {
    while (index < ledger.length && ledger[index].date.compareTo(day) <= 0) {
      actual += ledger[index++].principal;
    }
    return (actual + projected).clamp(0, maxPosting);
  }

  for (var i = 0; i < dates.length; i++) {
    final due = dates[i];
    final until = loanDay(due);
    final start = loanDate(from);
    final paid = payments[due] ?? (principal: 0, interest: 0);
    final startingBalance = balanceThrough(start);
    final breaks = <String>{
      due,
      for (final move in ledger.skip(index))
        if (move.date.compareTo(due) < 0) move.date,
      for (final rate in terms.rates)
        if (rate.effective.compareTo(start) > 0 &&
            rate.effective.compareTo(due) < 0)
          rate.effective,
    }.toList()..sort();
    var segment = from;
    var numerator = BigInt.zero;
    var balance = startingBalance;
    for (final end in breaks) {
      final segmentEnd = loanDay(end);
      numerator +=
          BigInt.from(terms.flat && balance > 0 ? original : balance) *
          BigInt.from(terms.rateOn(loanDate(segment))) *
          BigInt.from(segmentEnd.difference(segment).inDays);
      segment = segmentEnd;
      balance = balanceThrough(end);
    }
    final alignedStart = anchoredLoanDay(from, 0, terms.anchor) == from;
    final nominalEnd = anchoredLoanDay(
      from,
      terms.months,
      alignedStart ? terms.anchor : from.day,
    );
    final nominalDays = nominalEnd.difference(from).inDays;
    final denominator = switch (terms.basis) {
      LoanBasis.periodic => nominalDays * 12,
      LoanBasis.act365 => 365,
      LoanBasis.act360 => 360,
    };
    final fullPeriod = until.difference(from).inDays == nominalDays;
    final contractual = terms.periodInterest;
    final useManual =
        contractual != null &&
        (terms.basis == LoanBasis.periodic ? fullPeriod : i == 0) &&
        breaks.length == 1 &&
        terms.rateOn(start) == terms.bp &&
        startingBalance > 0 &&
        (terms.flat || startingBalance == original);
    final estimate = useManual
        ? contractual
        : _rounded(
            numerator *
                BigInt.from(
                  terms.basis == LoanBasis.periodic ? terms.months : 1,
                ),
            BigInt.from(10000 * denominator),
          ).toInt();
    final locked = lockedPeriods[due];
    final plannedInterest =
        interestOverrides[due] ??
        locked?.interest ??
        (terms.mode == LoanMode.flexible ? 0 : estimate);
    final interest = plannedInterest < paid.interest
        ? paid.interest
        : plannedInterest;
    final remainingPeriods = dates.length - i;
    final principalPaidOnTime =
        principalPaidByDue?[due] ??
        (principalPaidByDue == null ? paid.principal : 0);
    final outstanding = (balance + principalPaidOnTime - arrears).clamp(
      0,
      maxPosting,
    );
    final calculatedPrincipal =
        locked?.principal ??
        (remainingPeriods == 1
            ? outstanding
            : terms.mode == LoanMode.installment
            ? (outstanding + remainingPeriods - 1) ~/ remainingPeriods
            : 0);
    final principal = calculatedPrincipal < paid.principal
        ? paid.principal
        : calculatedPrincipal;
    final period = LoanPeriod(due, principal, interest, paid);
    periods.add(period);
    if (due.compareTo(today) >= 0) {
      projected -= period.principalLeft;
    } else {
      arrears += period.principalLeft;
    }
    from = until;
  }
  return periods;
}

typedef LoanReminder = ({String due, String target, bool overdue});

List<LoanReminder> loanReminders({
  required List<LoanPeriod> periods,
  required String maturity,
  required String today,
  required List<int> interestDays,
  required List<int> maturityDays,
}) {
  final reminders = <LoanReminder>{};
  void add(String due, List<int> offsets) {
    final date = loanDay(due);
    for (final days in offsets) {
      final target = loanDate(date.subtract(Duration(days: days)));
      if (target.compareTo(today) >= 0) {
        reminders.add((due: due, target: target, overdue: false));
      }
    }
    if (offsets.isNotEmpty) {
      final after = loanDate(date.add(const Duration(days: 1)));
      reminders.add((due: due, target: after, overdue: true));
    }
  }

  for (final period in periods.where((period) => period.interestLeft > 0)) {
    add(period.due, interestDays);
  }
  if (validBusinessDate(maturity) &&
      periods.any((period) => period.remaining > 0)) {
    add(maturity, maturityDays);
  }
  return reminders.toList()..sort((a, b) => a.target.compareTo(b.target));
}
