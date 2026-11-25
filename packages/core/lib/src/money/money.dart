import 'package:meta/meta.dart';

/// Indian GST classification of an invoice line. The rate a line is charged
/// comes from `gstPercentCharged`: the [GstRateTable] rate (clinic
/// configuration with history) when the clinic is GST registered, 0 when it
/// is not; never hard-coded at the call site.
enum GstClass {
  /// Health-care services by a registered dentist: exempt (SAC 999312,
  /// Notification 12/2017 entry 74). RCT, extraction, fillings, crowns and
  /// bridges fitted as part of treatment.
  exemptHealthcare('999312', 'Exempt health-care service'),

  /// Purely cosmetic dentistry (bleaching, smile-design veneers; SAC 999722).
  /// Taxable at 18% with ITC or, since 22 Sep 2025, arguably 5% without ITC;
  /// the rate is a clinic setting.
  cosmeticTaxable('999722', 'Cosmetic service (taxable)'),

  /// Goods sold over the counter (HSN 9021 artificial teeth / dental
  /// fittings, 3306 oral hygiene products): 5%.
  goods('9021', 'Goods (HSN)'),

  /// Any other taxable service at the standard rate (18%).
  standardTaxable('9993', 'Taxable service (standard rate)');

  const GstClass(this.defaultCode, this.description);

  /// Default SAC/HSN code; overridable per catalogue item.
  final String defaultCode;
  final String description;
}

/// India Standard Time (Asia/Kolkata): UTC+5:30 all year, as India keeps no
/// daylight saving.
const Duration _istOffset = Duration(hours: 5, minutes: 30);

/// The Indian calendar date of [instant], as UTC midnight of that date: the
/// form [GstRate.effectiveFrom] stores a date in. A rate set at [instant] is
/// dated by it, and [GstRateTable.rateAt] looks a rate up by it.
///
/// GST dates are Indian dates (a rate notified from 22 Sep 2025 applies from
/// 00:00 IST that day), so this uses India's fixed offset rather than the
/// device's time zone. A phone set to another zone (abroad, or by hand), or
/// a test machine's zone, would date a change and look a rate up by another
/// day. Asia/Kolkata has no daylight saving, so the fixed offset is exact
/// all year and needs no time-zone database, which Dart's core library does
/// not have.
DateTime indianDateOf(DateTime instant) {
  final ist = instant.toUtc().add(_istOffset);
  return DateTime.utc(ist.year, ist.month, ist.day);
}

/// One row of a clinic's GST rate history: [ratePercent] applies to
/// [gstClass] from [effectiveFrom] until the class's next row.
@immutable
class GstRate {
  const GstRate({
    required this.gstClass,
    required this.ratePercent,
    required this.inputTaxCreditAllowed,
    required this.effectiveFrom,
  });

  final GstClass gstClass;

  /// Total GST percentage (CGST + SGST), e.g. 0, 5, 18.
  final num ratePercent;
  final bool inputTaxCreditAllowed;

  /// The Indian calendar date the rate applies from, stored as UTC midnight
  /// of that date: `2025-09-22T00:00:00.000Z` is 22 Sep 2025. It is a date,
  /// not an instant. [GstRateTable.rateAt] compares it with the Indian date
  /// of the moment asked about ([indianDateOf]), so the rate is in force
  /// from 00:00 IST on that date, and a rate set now is dated
  /// `indianDateOf(now)`: today in India.
  final DateTime effectiveFrom;
}

/// A clinic's GST rate history, and the rate in force for a class at a
/// point in time: what a registered clinic charges documents issued from
/// now on (through `gstPercentCharged`). An issued invoice or estimate
/// keeps the rate on its own lines, so nothing recomputes it from here.
///
/// The table holds one row per class and effectiveFrom instant. Where the
/// rows given hold several for one class and instant (a history an older
/// build stacked), the one given later wins. It is the rate history a
/// registered clinic charges from: bills and the screens previewing them
/// read the rate through `gstPercentCharged`, which also knows that a clinic
/// without a GSTIN charges none.
class GstRateTable {
  /// A table of [rates], given in any order.
  GstRateTable(Iterable<GstRate> rates) : _rates = _normalized(rates);

  /// Defaults as of October 2026: exempt 0%, cosmetic 18% with ITC (the
  /// contested 5%-without-ITC reading is opt-in), goods 5%, standard 18%.
  factory GstRateTable.indiaDefaults() {
    final epoch = DateTime.utc(2017, 7, 1);
    return GstRateTable([
      GstRate(
        gstClass: GstClass.exemptHealthcare,
        ratePercent: 0,
        inputTaxCreditAllowed: false,
        effectiveFrom: epoch,
      ),
      GstRate(
        gstClass: GstClass.cosmeticTaxable,
        ratePercent: 18,
        inputTaxCreditAllowed: true,
        effectiveFrom: epoch,
      ),
      GstRate(
        gstClass: GstClass.goods,
        ratePercent: 5,
        inputTaxCreditAllowed: true,
        effectiveFrom: DateTime.utc(2025, 9, 22),
      ),
      GstRate(
        gstClass: GstClass.standardTaxable,
        ratePercent: 18,
        inputTaxCreditAllowed: true,
        effectiveFrom: epoch,
      ),
    ]);
  }

  final List<GstRate> _rates;

  /// The rows, one per class and effective date, by class then date.
  List<GstRate> get rates => _rates;

  /// The rate in force for [gstClass] at [at]: its row with the latest
  /// effectiveFrom on or before the Indian date of [at] ([indianDateOf]),
  /// or null when it has none. A rate from a date is in force from 00:00
  /// IST that day (18:30 UTC the day before), whatever time zone [at] is
  /// given in.
  GstRate? rateAt(GstClass gstClass, {required DateTime at}) {
    final day = indianDateOf(at);
    GstRate? best;
    for (final r in _rates) {
      if (r.gstClass == gstClass && !r.effectiveFrom.isAfter(day)) best = r;
    }
    return best;
  }

  /// The rate in force for [gstClass] at [at] (now when omitted). Throws a
  /// [StateError] when none is, so nothing is billed at a guessed rate.
  GstRate rateFor(GstClass gstClass, {DateTime? at}) {
    final when = at ?? DateTime.now();
    return rateAt(gstClass, at: when) ??
        (throw StateError('No GST rate configured for $gstClass at $when'));
  }

  /// This table with [rate] in force from its effectiveFrom. A row of its
  /// class on that date is replaced, and rows of other dates are never
  /// touched. When [rate] replaces a row and only restores the rate in force
  /// just before that date (same percent and ITC), no row is kept for the
  /// date, so changing a rate and changing it back on one day leaves the
  /// history as it was. A rate for a date that had no row is always kept,
  /// even when it repeats the rate in force: it still marks the date, so a
  /// later change to an earlier date stops there.
  GstRateTable withRate(GstRate rate) {
    final kept = [
      for (final r in _rates)
        if (r.gstClass != rate.gstClass ||
            !r.effectiveFrom.isAtSameMomentAs(rate.effectiveFrom))
          r,
    ];
    if (kept.length < _rates.length) {
      GstRate? before;
      for (final r in kept) {
        if (r.gstClass == rate.gstClass &&
            r.effectiveFrom.isBefore(rate.effectiveFrom)) {
          before = r;
        }
      }
      if (before != null &&
          before.ratePercent == rate.ratePercent &&
          before.inputTaxCreditAllowed == rate.inputTaxCreditAllowed) {
        return GstRateTable(kept);
      }
    }
    return GstRateTable([...kept, rate]);
  }

  /// One row per class and instant, the later of [rates] winning, sorted by
  /// class then date. The keys are unique, so the order does not depend on
  /// the sort being stable (Dart's is not above 33 elements).
  static List<GstRate> _normalized(Iterable<GstRate> rates) {
    final byKey = <(int, int), GstRate>{};
    for (final r in rates) {
      byKey[(r.gstClass.index, r.effectiveFrom.microsecondsSinceEpoch)] = r;
    }
    final sorted = byKey.values.toList()
      ..sort((a, b) {
        final c = a.gstClass.index.compareTo(b.gstClass.index);
        return c != 0 ? c : a.effectiveFrom.compareTo(b.effectiveFrom);
      });
    return List.unmodifiable(sorted);
  }
}

/// Money in integer paise (1/100 INR). Never use doubles for currency.
@immutable
class Money implements Comparable<Money> {
  const Money.paise(this.paise);

  const Money.zero() : paise = 0;

  /// Builds from whole rupees (and optional paise) without floating point.
  const Money.rupees(int rupees, [int extraPaise = 0])
    : paise = rupees * 100 + extraPaise;

  /// Parses `1,250`, `1250.50`, `₹ 1,250.5`. Returns null if unparseable.
  static Money? tryParse(String input) {
    final cleaned = input.replaceAll(RegExp(r'₹|Rs\.?|INR|[,\s]'), '');
    final match = RegExp(r'^(-?)(\d+)(?:\.(\d{1,2}))?$').firstMatch(cleaned);
    if (match == null) return null;
    final sign = match.group(1) == '-' ? -1 : 1;
    final rupees = int.parse(match.group(2)!);
    final fraction = (match.group(3) ?? '0').padRight(2, '0');
    return Money.paise(sign * (rupees * 100 + int.parse(fraction)));
  }

  final int paise;

  int get wholeRupees => paise ~/ 100;
  int get fractionPaise => paise.abs() % 100;
  bool get isZero => paise == 0;
  bool get isNegative => paise < 0;

  Money operator +(Money other) => Money.paise(paise + other.paise);
  Money operator -(Money other) => Money.paise(paise - other.paise);
  Money operator -() => Money.paise(-paise);
  bool operator <(Money other) => paise < other.paise;
  bool operator >(Money other) => paise > other.paise;
  bool operator <=(Money other) => paise <= other.paise;
  bool operator >=(Money other) => paise >= other.paise;

  /// Multiplies by a quantity.
  Money times(int quantity) => Money.paise(paise * quantity);

  /// Applies a percentage with banker's-neutral rounding to the nearest paisa
  /// (half away from zero), e.g. 18% GST on ₹1,000 = ₹180.00.
  Money percent(num percentage) {
    final raw = paise * percentage / 100;
    return Money.paise(raw.round());
  }

  /// Splits this amount into [parts] near-equal instalments whose sum is exact.
  List<Money> split(int parts) {
    assert(parts > 0);
    final base = paise ~/ parts;
    var remainder = paise - base * parts;
    return List.generate(parts, (_) {
      final extra = remainder > 0 ? 1 : 0;
      remainder -= extra;
      return Money.paise(base + extra);
    });
  }

  /// Indian-style grouping: `₹1,25,000.50`. Set [symbol] to false for
  /// contexts that add their own currency marker.
  String format({bool symbol = true, bool showPaise = true}) {
    final negative = paise < 0;
    final absRupees = paise.abs() ~/ 100;
    final grouped = _groupIndian(absRupees.toString());
    final paiseText = showPaise
        ? '.${(paise.abs() % 100).toString().padLeft(2, '0')}'
        : '';
    final body = '$grouped$paiseText';
    return '${negative ? '-' : ''}${symbol ? '₹' : ''}$body';
  }

  static String _groupIndian(String digits) {
    if (digits.length <= 3) return digits;
    final last3 = digits.substring(digits.length - 3);
    var rest = digits.substring(0, digits.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    return '${parts.join(',')},$last3';
  }

  Map<String, Object?> toJson() => {'paise': paise};

  factory Money.fromJson(Object? json) {
    if (json is int) return Money.paise(json);
    if (json is Map && json['paise'] is int) {
      return Money.paise(json['paise'] as int);
    }
    throw FormatException('Not a Money value', json);
  }

  @override
  int compareTo(Money other) => paise.compareTo(other.paise);

  @override
  bool operator ==(Object other) => other is Money && other.paise == paise;

  @override
  int get hashCode => paise.hashCode;

  @override
  String toString() => format();
}

/// Sum helper.
extension MoneyIterable on Iterable<Money> {
  Money get total => fold(const Money.zero(), (a, b) => a + b);
}
