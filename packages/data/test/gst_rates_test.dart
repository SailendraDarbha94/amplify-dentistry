import 'dart:math';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// The clinic's GST rate history (README.md, "GST rates"): one decoder for
/// every reader, and setGstRate as the only write, which replaces the row
/// of the date it sets.
void main() {
  late TestEnv env;

  setUp(() async => env = await TestEnv.open(withPatient: false));
  tearDown(() => env.close());

  final epoch = DateTime.utc(2017, 7, 1);
  final day = DateTime.utc(2026, 10, 18); // the date of t0
  const rowId = '$clinicId:${SettingKeys.gstRates}';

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

  Future<String?> raw() =>
      env.repos.clinics.getSetting(clinicId, SettingKeys.gstRates);

  /// Stores [json] as the setting's raw value (null removes the row), with
  /// no audit event and no outbox row, as a pull or an older build left it.
  Future<void> store(String? json) => json == null
      ? env.db.customStatement('DELETE FROM settings WHERE setting_key = ?', [
          SettingKeys.gstRates,
        ])
      : env.db.customStatement(
          'INSERT INTO settings (clinic_id, setting_key, value_json, '
          'updated_at) VALUES (?, ?, ?, ?) ON CONFLICT (clinic_id, '
          'setting_key) DO UPDATE SET value_json = excluded.value_json',
          [clinicId, SettingKeys.gstRates, json, dateToJson(t0)],
        );
  Future<List<AuditEvent>> events() =>
      env.repos.audit.forEntity(clinicId, 'Setting', rowId);
  Future<List<OutboxEntry>> queued() async => [
    for (final o in await env.repos.outbox.pending(clinicId))
      if (o.rowId == rowId) o,
  ];
  List<(num, bool, DateTime)> cosmeticRows(String json) => [
    for (final r in gstRatesFromJson(json))
      if (r.gstClass == GstClass.cosmeticTaxable)
        (r.ratePercent, r.inputTaxCreditAllowed, r.effectiveFrom),
  ];
  String defaultsJson() => gstRatesToJson(GstRateTable.indiaDefaults().rates);

  test('the seeded history is the JSON earlier builds wrote', () async {
    const seeded =
        '[{"gstClass":"exemptHealthcare","ratePercent":0,'
        '"inputTaxCreditAllowed":false,'
        '"effectiveFrom":"2017-07-01T00:00:00.000Z"},'
        '{"gstClass":"cosmeticTaxable","ratePercent":18,'
        '"inputTaxCreditAllowed":true,'
        '"effectiveFrom":"2017-07-01T00:00:00.000Z"},'
        '{"gstClass":"goods","ratePercent":5,"inputTaxCreditAllowed":true,'
        '"effectiveFrom":"2025-09-22T00:00:00.000Z"},'
        '{"gstClass":"standardTaxable","ratePercent":18,'
        '"inputTaxCreditAllowed":true,'
        '"effectiveFrom":"2017-07-01T00:00:00.000Z"}]';
    expect(await raw(), seeded);
    expect(gstRatesToJson(defaultGstRates()), seeded);
    expect(defaultsJson(), seeded);
  });

  test('unset, empty and one-class histories read the defaults for the '
      'missing classes, the same through every reader', () async {
    final clinics = env.repos.clinics;
    for (final stored in <String?>[
      null,
      '[]',
      gstRatesToJson([cosmetic(5, day, itc: false)]),
      gstRatesToJson([
        ...defaultGstRates(),
        cosmetic(5, day, itc: false),
        cosmetic(18, day),
      ]),
    ]) {
      await store(stored);
      final decoded = gstRatesToJson(gstRateTableFromSetting(stored).rates);
      expect(gstRatesToJson(await clinics.loadGstRates(clinicId)), decoded);
      expect(
        gstRatesToJson((await clinics.loadGstRateTable(clinicId)).rates),
        decoded,
      );
      final table = gstRateTableFromSetting(stored);
      expect({
        for (final r in table.rates) r.gstClass,
      }, GstClass.values.toSet());
      for (final c in GstClass.values) {
        expect(table.rateAt(c, at: t0), isNotNull, reason: '$c in $stored');
      }
    }
    expect(gstRatesToJson(gstRateTableFromSetting(null).rates), defaultsJson());
    expect(gstRatesToJson(gstRateTableFromSetting('[]').rates), defaultsJson());
    // A class the clinic has rows for is never layered with the defaults.
    final partial = gstRateTableFromSetting(
      gstRatesToJson([cosmetic(5, day, itc: false)]),
    );
    expect(
      [
        for (final r in partial.rates)
          if (r.gstClass == GstClass.cosmeticTaxable) r.ratePercent,
      ],
      [5],
    );
  });

  test('setGstRate replaces a same-date row and records each change', () async {
    final clinics = env.repos.clinics;
    await clinics.setGstRate(ctx, cosmetic(12, day));
    await clinics.setGstRate(ctx, cosmetic(5, day, itc: false));
    final stored = (await raw())!;
    expect(cosmeticRows(stored), [(18, true, epoch), (5, false, day)]);
    final table = await clinics.loadGstRateTable(clinicId);
    expect(table.rateFor(GstClass.cosmeticTaxable, at: t0).ratePercent, 5);

    final log = await events();
    expect(log, hasLength(3)); // the seed, then one per change
    expect(log.last.after!['value'], stored);
    expect(log.last.before!['value'], contains('"ratePercent":12'));
    final outbox = await queued();
    expect(outbox, hasLength(3));
    expect(outbox.last.payload['value'], stored);

    // Ending on the higher rate gives the higher rate: the later row wins.
    await clinics.setGstRate(ctx, cosmetic(28, day));
    expect(cosmeticRows((await raw())!), [(18, true, epoch), (28, true, day)]);
  });

  test('a rate changed and changed back on one day leaves the seeded '
      'history', () async {
    final clinics = env.repos.clinics;
    final seeded = await raw();
    await clinics.setGstRate(ctx, cosmetic(5, day, itc: false));
    await clinics.setGstRate(ctx, cosmetic(18, day));
    expect(await raw(), seeded);
    expect(await events(), hasLength(3));
  });

  test('setting the rate already in force writes nothing, whatever key '
      'order the stored JSON has', () async {
    final clinics = env.repos.clinics;
    // A pull stores the server's jsonb copy: keys by length, then bytes.
    final pulled = [
      for (final r in defaultGstRates())
        '{"gstClass": "${r.gstClass.name}", "ratePercent": ${r.ratePercent}, '
            '"effectiveFrom": "${dateToJson(r.effectiveFrom)}", '
            '"inputTaxCreditAllowed": ${r.inputTaxCreditAllowed}}',
    ].join(', ');
    await store('[$pulled]');
    final before = await raw();
    await clinics.setGstRate(ctx, cosmetic(18, epoch));
    expect(await raw(), before);
    expect(await events(), hasLength(1));
    expect(await queued(), hasLength(1));

    // A rate for a date without a row is kept, even one that repeats the
    // rate in force; then a real change.
    await clinics.setGstRate(ctx, cosmetic(18, day));
    expect(await events(), hasLength(2));
    expect(await queued(), hasLength(2));
    await clinics.setGstRate(ctx, cosmetic(5, day, itc: false));
    expect(await events(), hasLength(3));
    expect(await queued(), hasLength(3));
    expect(cosmeticRows((await raw())!), [(18, true, epoch), (5, false, day)]);
  });

  test(
    'an unset or empty history keeps every class when a rate is set',
    () async {
      for (final stored in <String?>[null, '[]']) {
        await store(stored);
        await env.repos.clinics.setGstRate(ctx, cosmetic(5, day, itc: false));
        final json = (await raw())!;
        expect({
          for (final r in gstRatesFromJson(json)) r.gstClass,
        }, GstClass.values.toSet());
        expect(cosmeticRows(json), [(18, true, epoch), (5, false, day)]);
      }
    },
  );

  test('two edits at once both survive', () async {
    final clinics = env.repos.clinics;
    await Future.wait([
      clinics.setGstRate(ctx, goods(12, day)),
      clinics.setGstRate(ctx, cosmetic(5, day, itc: false)),
    ]);
    final table = await clinics.loadGstRateTable(clinicId);
    expect(table.rateFor(GstClass.goods, at: t0).ratePercent, 12);
    expect(table.rateFor(GstClass.cosmeticTaxable, at: t0).ratePercent, 5);
  });

  test('invoices and estimates are charged a rate from 00:00 IST on its '
      'date', () async {
    await env.repos.patients.upsert(ctx, patient());
    // 5% from 19 Oct, which begins in India at 18:30 UTC on 18 Oct.
    await env.repos.clinics.setGstRate(
      ctx,
      cosmetic(5, DateTime.utc(2026, 10, 19), itc: false),
    );
    final plans = env.repos.treatmentPlans;
    await plans.savePlan(ctx, plan(), [
      planLine(
        code: 'WHITENING-OFFICE',
        unitFee: const Money.rupees(10000),
        gstClass: GstClass.cosmeticTaxable,
      ),
    ]);
    // 23:59 IST on 18 Oct: the rate before.
    final before = await plans.estimateFromPlan(
      ctx,
      'plan-1',
      at: DateTime.utc(2026, 10, 18, 18, 29),
    );
    expect(before.lines.single.taxRatePercent, 18);
    // 00:30 and 05:29 IST on 19 Oct, while UTC still reads 18 Oct.
    final billing = env.repos.billing;
    await billing.saveDraft(ctx, draftInvoice());
    final issued = await billing.issueInvoice(
      ctx,
      'inv-1',
      at: DateTime.utc(2026, 10, 18, 19),
    );
    expect(
      issued.lines
          .singleWhere((l) => l.gstClass == GstClass.cosmeticTaxable)
          .taxRatePercent,
      5,
    );
    final after = await plans.estimateFromPlan(
      ctx,
      'plan-1',
      at: DateTime.utc(2026, 10, 18, 23, 59),
      justification: 'GST rate changed',
    );
    expect(after.lines.single.taxRatePercent, 5);
  });

  test('exempt health care stays at 0%', () async {
    final before = await raw();
    await expectLater(
      env.repos.clinics.setGstRate(
        ctx,
        GstRate(
          gstClass: GstClass.exemptHealthcare,
          ratePercent: 5,
          inputTaxCreditAllowed: false,
          effectiveFrom: day,
        ),
      ),
      throwsArgumentError,
    );
    expect(await raw(), before);
  });

  test('an exempt rate above 0% an older build saved is not charged, and '
      'the next change drops it', () async {
    final clinics = env.repos.clinics;
    GstRate exempt(num percent, DateTime from) => GstRate(
      gstClass: GstClass.exemptHealthcare,
      ratePercent: percent,
      inputTaxCreditAllowed: false,
      effectiveFrom: from,
    );
    List<num> exemptRates(Iterable<GstRate> rates) => [
      for (final r in rates)
        if (r.gstClass == GstClass.exemptHealthcare) r.ratePercent,
    ];
    await store(gstRatesToJson([...defaultGstRates(), exempt(18, day)]));
    var table = await clinics.loadGstRateTable(clinicId);
    expect(table.rateFor(GstClass.exemptHealthcare, at: t0).ratePercent, 0);
    expect(exemptRates(table.rates), [0]);
    // With only such a row, the default 0% comes back.
    await store(
      gstRatesToJson([
        exempt(5, epoch),
        for (final r in defaultGstRates())
          if (r.gstClass != GstClass.exemptHealthcare) r,
      ]),
    );
    table = await clinics.loadGstRateTable(clinicId);
    expect(table.rateFor(GstClass.exemptHealthcare, at: t0).ratePercent, 0);
    await clinics.setGstRate(ctx, goods(12, day));
    expect(exemptRates(gstRatesFromJson((await raw())!)), [0]);
  });

  group('a history an older build stacked', () {
    // The older page appended a row per change and sorted by class then
    // date; its billing sorted by date and charged the last row in force.
    List<GstRate> olderSave(List<GstRate> rates, GstRate rate) =>
        [...rates, rate]..sort((a, b) {
          final c = a.gstClass.index.compareTo(b.gstClass.index);
          return c != 0 ? c : a.effectiveFrom.compareTo(b.effectiveFrom);
        });
    GstRate olderBilling(String json, GstClass c, DateTime at) {
      final sorted = gstRatesFromJson(json)
        ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
      GstRate? best;
      for (final r in sorted) {
        if (r.gstClass == c && !r.effectiveFrom.isAfter(at)) best = r;
      }
      return best!;
    }

    /// The JSON the older page left after [changes], each a rate set on
    /// top of the seeded history.
    String replay(Iterable<GstRate> changes) {
      var rates = defaultGstRates();
      for (final rate in changes) {
        rates = olderSave(rates, rate);
      }
      return gstRatesToJson(rates);
    }

    /// The cosmetic toggle on [on]: 5% without ITC, or 18% with ITC.
    GstRate toggle(DateTime on, {required bool five}) =>
        five ? cosmetic(5, on, itc: false) : cosmetic(18, on);

    final dayBefore = DateTime.utc(2026, 10, 17);
    final twoDaysBefore = DateTime.utc(2026, 10, 16);

    test('is charged the rate its billing already charged, at any length '
        'and over several dates', () {
      final random = Random(7);
      final dates = [twoDaysBefore, dayBefore, day];
      final histories = <List<GstRate>>[
        // One date, up to 60 changes.
        for (var n = 1; n <= 60; n++)
          [for (var i = 0; i < n; i++) toggle(day, five: i.isEven)],
        // Two dates: k1 changes the day before, then k2 on the day.
        for (var k1 = 1; k1 <= 40; k1++)
          for (var k2 = 1; k2 <= 40; k2++)
            [
              for (var i = 0; i < k1; i++) toggle(dayBefore, five: i.isEven),
              for (var i = 0; i < k2; i++) toggle(day, five: i.isOdd),
            ],
        // Toggles and Add rate entries of another class over three dates.
        for (var k = 0; k < 200; k++)
          [
            for (var i = 0; i < 10 + random.nextInt(60); i++)
              random.nextInt(4) == 0
                  ? goods(random.nextInt(29), dates[random.nextInt(3)])
                  : toggle(dates[random.nextInt(3)], five: random.nextBool()),
          ],
      ];
      final instants = [
        t0,
        DateTime.utc(2026, 10, 17, 12),
        DateTime.utc(2026, 10, 16, 12),
      ];
      for (final changes in histories) {
        final json = replay(changes);
        final table = gstRateTableFromSetting(json);
        for (final at in instants) {
          for (final c in [GstClass.cosmeticTaxable, GstClass.goods]) {
            final was = olderBilling(json, c, at);
            final now = table.rateFor(c, at: at);
            expect(
              (now.ratePercent, now.inputTaxCreditAllowed),
              (was.ratePercent, was.inputTaxCreditAllowed),
              reason: '${changes.length} changes, $c at $at',
            );
          }
        }
      }
    });

    test('bills invoices and estimates at the later row', () async {
      await env.repos.patients.upsert(ctx, patient());
      // 5% then 18% on one day.
      await store(replay([toggle(day, five: true), toggle(day, five: false)]));
      final billing = env.repos.billing;
      await billing.saveDraft(ctx, draftInvoice());
      final issued = await billing.issueInvoice(ctx, 'inv-1', at: t0);
      final whitening = issued.lines.singleWhere(
        (l) => l.gstClass == GstClass.cosmeticTaxable,
      );
      expect(whitening.taxRatePercent, 18);

      final plans = env.repos.treatmentPlans;
      await plans.savePlan(ctx, plan(), [
        planLine(
          code: 'WHITENING-OFFICE',
          unitFee: const Money.rupees(10000),
          gstClass: GstClass.cosmeticTaxable,
        ),
      ]);
      final estimate = await plans.estimateFromPlan(ctx, 'plan-1', at: t0);
      expect(estimate.lines.single.taxRatePercent, 18);
    });

    test('is written back with one row per date and every class, even by a '
        'change that alters no rate', () async {
      for (final stored in [
        // 18% then 5% on one day.
        replay([toggle(day, five: false), toggle(day, five: true)]),
        gstRatesToJson([cosmetic(5, day, itc: false)]),
      ]) {
        await store(stored);
        final logged = (await events()).length;
        await env.repos.clinics.setGstRate(ctx, cosmetic(5, day, itc: false));
        final json = (await raw())!;
        expect(json, gstRatesToJson(gstRateTableFromSetting(stored).rates));
        final rows = gstRatesFromJson(json);
        expect({for (final r in rows) r.gstClass}, GstClass.values.toSet());
        expect(cosmeticRows(json).where((r) => r.$3 == day), [(5, false, day)]);
        expect(await events(), hasLength(logged + 1));
      }
    });

    test('is rewritten with one row per date on the next change', () async {
      await store(
        replay([for (var i = 0; i < 4; i++) toggle(day, five: i.isEven)]),
      );
      await env.repos.clinics.setGstRate(ctx, goods(12, day));
      final json = (await raw())!;
      expect(cosmeticRows(json), [(18, true, epoch), (18, true, day)]);
      expect(
        gstRateTableFromSetting(json)
            .rateFor(GstClass.goods, at: t0)
            .ratePercent,
        12,
      );
    });
  });
}
