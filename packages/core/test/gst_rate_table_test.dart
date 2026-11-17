import 'package:ampdent_core/ampdent_core.dart';
import 'package:test/test.dart';

/// The GST rate history every screen and bill reads (money.dart,
/// GstRateTable): one row per class and date, the later row of a date
/// winning, and a rate set for a date replacing that date's row.
void main() {
  final epoch = DateTime.utc(2017, 7, 1);
  final yesterday = DateTime.utc(2026, 10, 24);
  final day = DateTime.utc(2026, 10, 25);
  final noon = DateTime.utc(2026, 10, 25, 12);

  GstRate cosmetic(num percent, DateTime from, {bool itc = true}) => GstRate(
    gstClass: GstClass.cosmeticTaxable,
    ratePercent: percent,
    inputTaxCreditAllowed: itc,
    effectiveFrom: from,
  );
  GstRate goods(num percent, DateTime from) => GstRate(
    gstClass: GstClass.goods,
    ratePercent: percent,
    inputTaxCreditAllowed: true,
    effectiveFrom: from,
  );

  /// A row as a record, so rows compare without GstRate equality.
  (GstClass, num, bool, DateTime) row(GstRate r) =>
      (r.gstClass, r.ratePercent, r.inputTaxCreditAllowed, r.effectiveFrom);
  List<(GstClass, num, bool, DateTime)> rowsOf(
    GstRateTable table,
    GstClass gstClass,
  ) => [
    for (final r in table.rates)
      if (r.gstClass == gstClass) row(r),
  ];
  final defaults = GstRateTable.indiaDefaults().rates;

  test('defaults and history', () {
    final table = GstRateTable.indiaDefaults();
    expect(table.rateFor(GstClass.exemptHealthcare).ratePercent, 0);
    expect(table.rateFor(GstClass.cosmeticTaxable).ratePercent, 18);
    expect(table.rateFor(GstClass.goods).ratePercent, 5);
    final custom = GstRateTable([
      cosmetic(18, epoch),
      cosmetic(5, DateTime.utc(2025, 9, 22), itc: false),
    ]);
    expect(
      custom
          .rateFor(GstClass.cosmeticTaxable, at: DateTime.utc(2025, 1, 1))
          .ratePercent,
      18,
    );
    expect(
      custom
          .rateFor(GstClass.cosmeticTaxable, at: DateTime.utc(2026, 1, 1))
          .ratePercent,
      5,
    );
  });

  test('same-day rows: the later one wins and is the only one kept', () {
    final up = GstRateTable([
      ...defaults,
      cosmetic(5, day, itc: false),
      cosmetic(18, day),
    ]);
    expect(row(up.rateAt(GstClass.cosmeticTaxable, at: noon)!), (
      GstClass.cosmeticTaxable,
      18,
      true,
      day,
    ));
    expect(rowsOf(up, GstClass.cosmeticTaxable), [
      (GstClass.cosmeticTaxable, 18, true, epoch),
      (GstClass.cosmeticTaxable, 18, true, day),
    ]);
    // The other way round the lower, no-ITC rate wins: the rule is the
    // later row, not the higher rate or the ITC row.
    final down = GstRateTable([
      ...defaults,
      cosmetic(18, day),
      cosmetic(5, day, itc: false),
    ]);
    expect(row(down.rateFor(GstClass.cosmeticTaxable, at: noon)), (
      GstClass.cosmeticTaxable,
      5,
      false,
      day,
    ));
    expect(rowsOf(down, GstClass.cosmeticTaxable), hasLength(2));
  });

  test('many same-day rows: list order decides, whatever the length', () {
    // 41 cosmetic rows: past the 33 elements up to which Dart's sort is
    // stable, so a rule that leaned on a stable sort would pick another.
    final stacked = [
      ...defaults,
      for (var i = 0; i < 40; i++) cosmetic(i, day),
    ];
    final forward = GstRateTable(stacked);
    expect(forward.rateFor(GstClass.cosmeticTaxable, at: noon).ratePercent, 39);
    expect(rowsOf(forward, GstClass.cosmeticTaxable), hasLength(2));
    final backward = GstRateTable(stacked.reversed);
    expect(backward.rateFor(GstClass.cosmeticTaxable, at: noon).ratePercent, 0);
  });

  test('rows are ordered by class then date; a shared date keeps each '
      'class', () {
    expect(defaults.map((r) => r.gstClass), GstClass.values);
    final table = GstRateTable([
      defaults[3],
      goods(12, day),
      defaults[2],
      cosmetic(5, day),
      defaults[1],
      defaults[0],
    ]);
    expect(table.rates.map(row), [
      row(defaults[0]),
      row(defaults[1]),
      (GstClass.cosmeticTaxable, 5, true, day),
      row(defaults[2]),
      (GstClass.goods, 12, true, day),
      row(defaults[3]),
    ]);
  });

  test('one instant in UTC and in local time is one row', () {
    final table = GstRateTable([cosmetic(18, day), cosmetic(5, day.toLocal())]);
    expect(table.rates, hasLength(1));
    expect(table.rateFor(GstClass.cosmeticTaxable, at: noon).ratePercent, 5);
  });

  test('withRate replaces only its own date and class', () {
    final base = GstRateTable([...defaults, goods(12, day)]);
    final edited = base
        .withRate(cosmetic(5, yesterday, itc: false))
        .withRate(cosmetic(12, day))
        .withRate(cosmetic(28, day));
    expect(rowsOf(edited, GstClass.cosmeticTaxable), [
      (GstClass.cosmeticTaxable, 18, true, epoch),
      (GstClass.cosmeticTaxable, 5, false, yesterday),
      (GstClass.cosmeticTaxable, 28, true, day),
    ]);
    expect(
      edited
          .rateFor(GstClass.cosmeticTaxable, at: DateTime.utc(2026, 10, 24, 12))
          .ratePercent,
      5,
    );
    expect(edited.rateFor(GstClass.cosmeticTaxable, at: noon).ratePercent, 28);
    // The goods row of the same date is another class's: it stays.
    expect(rowsOf(edited, GstClass.goods).last, (
      GstClass.goods,
      12,
      true,
      day,
    ));
    // A table never changes in place.
    expect(base.rateFor(GstClass.cosmeticTaxable, at: noon).ratePercent, 18);
  });

  test('withRate drops a same-date row that only restores the rate in '
      'force before it', () {
    final base = GstRateTable.indiaDefaults();
    // 5% and back to 18% on one day: the history is as it was.
    final undone = base
        .withRate(cosmetic(5, day, itc: false))
        .withRate(cosmetic(18, day));
    expect(rowsOf(undone, GstClass.cosmeticTaxable), [
      (GstClass.cosmeticTaxable, 18, true, epoch),
    ]);
    expect(undone.rates.map(row), base.rates.map(row));
    // Back to the same percent without ITC is another rate: the row stays.
    final changed = base
        .withRate(cosmetic(5, day, itc: false))
        .withRate(cosmetic(18, day, itc: false));
    expect(rowsOf(changed, GstClass.cosmeticTaxable), [
      (GstClass.cosmeticTaxable, 18, true, epoch),
      (GstClass.cosmeticTaxable, 18, false, day),
    ]);
  });

  test('withRate keeps a rate for a date without a row, even one that '
      'repeats the rate in force', () {
    final base = GstRateTable.indiaDefaults();
    expect(rowsOf(base.withRate(cosmetic(18, day)), GstClass.cosmeticTaxable), [
      (GstClass.cosmeticTaxable, 18, true, epoch),
      (GstClass.cosmeticTaxable, 18, true, day),
    ]);
    final scheduled = base
        .withRate(cosmetic(5, yesterday, itc: false))
        .withRate(cosmetic(5, day, itc: false));
    expect(rowsOf(scheduled, GstClass.cosmeticTaxable), [
      (GstClass.cosmeticTaxable, 18, true, epoch),
      (GstClass.cosmeticTaxable, 5, false, yesterday),
      (GstClass.cosmeticTaxable, 5, false, day),
    ]);
  });

  test('a rate scheduled for a later date outlives an undo of an earlier '
      'change', () {
    final nov20 = DateTime.utc(2026, 11, 20);
    final nov25 = DateTime.utc(2026, 11, 25);
    final dec1 = DateTime.utc(2026, 12, 1);
    final dec2 = DateTime.utc(2026, 12, 2, 12);
    // 5% from 20 Nov by the toggle, then 5% from 1 Dec (the official
    // date), then the early start undone on 25 Nov.
    final table = GstRateTable.indiaDefaults()
        .withRate(cosmetic(5, nov20, itc: false))
        .withRate(cosmetic(5, dec1, itc: false))
        .withRate(cosmetic(18, nov25));
    expect(row(table.rateFor(GstClass.cosmeticTaxable, at: dec2)), (
      GstClass.cosmeticTaxable,
      5,
      false,
      dec1,
    ));
    // The same, undone on 20 Nov itself.
    final sameDay = GstRateTable.indiaDefaults()
        .withRate(cosmetic(5, nov20, itc: false))
        .withRate(cosmetic(5, dec1, itc: false))
        .withRate(cosmetic(18, nov20));
    expect(rowsOf(sameDay, GstClass.cosmeticTaxable), [
      (GstClass.cosmeticTaxable, 18, true, epoch),
      (GstClass.cosmeticTaxable, 5, false, dec1),
    ]);
  });

  test('withRate compares with the rate in force just before the date, not '
      "with the class's latest row", () {
    final nov1 = DateTime.utc(2026, 11, 1);
    final table = GstRateTable([
      ...defaults,
      cosmetic(12, day),
      cosmetic(5, nov1, itc: false),
    ]).withRate(cosmetic(5, day, itc: false));
    expect(rowsOf(table, GstClass.cosmeticTaxable), [
      (GstClass.cosmeticTaxable, 18, true, epoch),
      (GstClass.cosmeticTaxable, 5, false, day),
      (GstClass.cosmeticTaxable, 5, false, nov1),
    ]);
    expect(table.rateFor(GstClass.cosmeticTaxable, at: noon).ratePercent, 5);
  });

  test("a rate dated before its class's first row is kept", () {
    final jan2025 = DateTime.utc(2025, 1, 1);
    final table = GstRateTable.indiaDefaults().withRate(goods(12, jan2025));
    expect(rowsOf(table, GstClass.goods), [
      (GstClass.goods, 12, true, jan2025),
      (GstClass.goods, 5, true, DateTime.utc(2025, 9, 22)),
    ]);
    expect(
      table.rateFor(GstClass.goods, at: DateTime.utc(2025, 6, 1)).ratePercent,
      12,
    );
  });

  test('a rate is in force from its effectiveFrom instant', () {
    final table = GstRateTable([cosmetic(18, epoch), cosmetic(5, day)]);
    expect(table.rateAt(GstClass.cosmeticTaxable, at: day)!.ratePercent, 5);
    expect(
      table
          .rateAt(
            GstClass.cosmeticTaxable,
            at: day.subtract(const Duration(microseconds: 1)),
          )!
          .ratePercent,
      18,
    );
    final beforeEpoch = DateTime.utc(2017, 6, 30);
    expect(table.rateAt(GstClass.cosmeticTaxable, at: beforeEpoch), isNull);
    expect(table.rateAt(GstClass.goods, at: noon), isNull);
    expect(
      () => table.rateFor(GstClass.goods, at: noon),
      throwsA(isA<StateError>()),
    );
    expect(
      () => table.rateFor(GstClass.cosmeticTaxable, at: beforeEpoch),
      throwsA(isA<StateError>()),
    );
  });

  test('rates is a read-only snapshot', () {
    final source = [...defaults];
    final table = GstRateTable(source);
    expect(() => table.rates.add(cosmetic(5, day)), throwsUnsupportedError);
    source.add(cosmetic(5, day));
    expect(table.rateFor(GstClass.cosmeticTaxable, at: noon).ratePercent, 18);
  });
}
