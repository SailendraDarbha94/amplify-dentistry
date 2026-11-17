import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/settings/gst_rates_page.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_env.dart';

/// Settings > GST shows the rate billing charges, also after several
/// changes on one day, and a rate set for a date replaces that date's row.
/// The day is India's: instants are built in UTC, so no result depends on
/// the machine's time zone.
void main() {
  late AppTestEnv env;

  // 17:30 IST: the same calendar date in UTC and in India.
  final pinned = DateTime.utc(2026, 10, 25, 12);
  final today = DateTime.utc(2026, 10, 25);
  final epoch = DateTime.utc(2017, 7, 1);

  /// The page's clock: [pinned] unless a test moves it.
  late DateTime now;

  setUp(() async {
    now = pinned;
    env = await AppTestEnv.open(
      overrides: [clockProvider.overrideWithValue(() => now)],
    );
  });
  tearDown(() => env.close());

  GstRate cosmetic(num percent, DateTime from, {bool itc = true}) => GstRate(
    gstClass: GstClass.cosmeticTaxable,
    ratePercent: percent,
    inputTaxCreditAllowed: itc,
    effectiveFrom: from,
  );

  Future<void> openPage(WidgetTester tester) async {
    await env.pumpApp(tester);
    await env.go(tester, '/settings/gst');
    expect(env.location, '/settings/gst');
  }

  Finder badgeOf(GstClass c) => find.byKey(ValueKey('gst-current-${c.name}'));
  String badge(WidgetTester tester, GstClass c) =>
      tester.widget<StatusBadge>(badgeOf(c)).label;
  final toggleFinder = find.byKey(const ValueKey('gst-cosmetic-toggle'));
  Set<CosmeticGstOption> toggle(WidgetTester tester) =>
      tester.widget<SegmentedButton<CosmeticGstOption>>(toggleFinder).selected;
  Finder card(GstClass c) =>
      find.ancestor(of: badgeOf(c), matching: find.byType(SectionCard));
  Finder rowsIn(GstClass c, {DateTime? from}) => find.descendant(
    of: card(c),
    matching: from == null
        ? find.textContaining('From ')
        : find.text('From ${AppFormat.date(from)}'),
    skipOffstage: false,
  );

  Future<void> tapOption(WidgetTester tester, String label) async {
    await tester.ensureVisible(toggleFinder);
    await settle(tester, frames: 2);
    await tester.tap(
      find.descendant(of: toggleFinder, matching: find.text(label)),
    );
    await settle(tester);
  }

  /// The cosmetic rate billing charges now, from the stored history and
  /// from the table every screen watches.
  Future<(num, num)> charged() async {
    final stored = await env.repos.clinics.loadGstRateTable(testClinicId);
    final shared = env.container.read(gstRateTableProvider).requireValue;
    return (
      stored.rateFor(GstClass.cosmeticTaxable, at: now).ratePercent,
      shared.rateFor(GstClass.cosmeticTaxable, at: now).ratePercent,
    );
  }

  /// The stored cosmetic rows, oldest first.
  Future<List<(num, bool, DateTime)>> storedCosmetic() async => [
    for (final r in gstRatesFromJson(
      (await env.repos.clinics.getSetting(testClinicId, SettingKeys.gstRates))!,
    ))
      if (r.gstClass == GstClass.cosmeticTaxable)
        (r.ratePercent, r.inputTaxCreditAllowed, r.effectiveFrom),
  ];

  /// Opens Add rate for [c] and types [percent] when given, leaving the
  /// dialog open.
  Future<void> addRate(
    WidgetTester tester,
    GstClass c, [
    String? percent,
  ]) async {
    final add = find.byKey(ValueKey('gst-add-${c.name}'));
    await tester.scrollUntilVisible(
      add,
      120,
      scrollable: find
          .descendant(
            of: find.byType(GstRatesPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await settle(tester, frames: 2);
    await tester.tap(add);
    await settle(tester);
    if (percent != null) {
      await tester.enterText(
        find.byKey(const ValueKey('gst-rate-percent')),
        percent,
      );
      await settle(tester, frames: 2);
    }
  }

  Future<void> saveRate(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('gst-rate-save')));
    await settle(tester);
  }

  testWidgets('cosmetic changes on one day show what billing charges', (
    tester,
  ) async {
    await openPage(tester);
    expect(badge(tester, GstClass.cosmeticTaxable), '18%');
    expect(toggle(tester), {CosmeticGstOption.standard18});

    await tapOption(tester, '5% no ITC');
    expect(badge(tester, GstClass.cosmeticTaxable), '5%');
    expect(toggle(tester), {CosmeticGstOption.concessional5});
    expect(rowsIn(GstClass.cosmeticTaxable, from: today), findsOneWidget);
    expect(await charged(), (5, 5));

    await tapOption(tester, '18% with ITC');
    expect(badge(tester, GstClass.cosmeticTaxable), '18%');
    expect(toggle(tester), {CosmeticGstOption.standard18});
    // Back to the rate in force before today: no row is left for today.
    expect(rowsIn(GstClass.cosmeticTaxable, from: today), findsNothing);
    expect(rowsIn(GstClass.cosmeticTaxable), findsOneWidget);
    expect(await charged(), (18, 18));

    await tapOption(tester, '5% no ITC');
    expect(badge(tester, GstClass.cosmeticTaxable), '5%');
    expect(toggle(tester), {CosmeticGstOption.concessional5});
    expect(rowsIn(GstClass.cosmeticTaxable, from: today), findsOneWidget);
    expect(await charged(), (5, 5));
  });

  testWidgets('a history an older build stacked shows the rate billing '
      'charges, and the next change leaves one row for the day', (
    tester,
  ) async {
    // As the older page stored 5% then 18% on one day: by class then date,
    // same-day rows in the order they were set.
    await env.repos.clinics.setSetting(
      testCtx,
      SettingKeys.gstRates,
      gstRatesToJson([
        for (final r in GstRateTable.indiaDefaults().rates)
          if (r.gstClass == GstClass.cosmeticTaxable) ...[
            r,
            cosmetic(5, today, itc: false),
            cosmetic(18, today),
          ] else
            r,
      ]),
    );
    await openPage(tester);
    expect(badge(tester, GstClass.cosmeticTaxable), '18%');
    expect(toggle(tester), {CosmeticGstOption.standard18});
    expect(rowsIn(GstClass.cosmeticTaxable, from: today), findsOneWidget);
    expect(rowsIn(GstClass.cosmeticTaxable), findsNWidgets(2));
    expect(await charged(), (18, 18));

    await tapOption(tester, '5% no ITC');
    expect(await storedCosmetic(), [(18, true, epoch), (5, false, today)]);
  });

  testWidgets('the current rate follows the clock, not the latest row', (
    tester,
  ) async {
    final later = DateTime.utc(2026, 11, 1);
    await env.repos.clinics.setGstRate(testCtx, cosmetic(5, later, itc: false));
    await openPage(tester);
    expect(badge(tester, GstClass.cosmeticTaxable), '18%');
    expect(toggle(tester), {CosmeticGstOption.standard18});
    expect(rowsIn(GstClass.cosmeticTaxable, from: later), findsOneWidget);
  });

  testWidgets('two rates from one date through Add rate leave one row, and '
      'the dialog says which it replaces', (tester) async {
    await openPage(tester);

    // Another class's row on the same day is not the one replaced.
    await tapOption(tester, '5% no ITC');
    await addRate(tester, GstClass.goods, '12');
    expect(find.byKey(const ValueKey('gst-rate-replaces')), findsNothing);
    await saveRate(tester);
    expect(badge(tester, GstClass.goods), '12%');

    await addRate(tester, GstClass.goods, '18');
    expect(
      find.text(
        MobileStrings.gstRateReplaces('12%  ·  ITC', AppFormat.date(today)),
      ),
      findsOneWidget,
    );
    await saveRate(tester);
    expect(badge(tester, GstClass.goods), '18%');
    expect(rowsIn(GstClass.goods, from: today), findsOneWidget);
    final stored = await env.repos.clinics.loadGstRateTable(testClinicId);
    expect(stored.rateFor(GstClass.goods, at: pinned).ratePercent, 18);
  });

  testWidgets('the Add rate dialog names the row of the date picked', (
    tester,
  ) async {
    await openPage(tester);
    await addRate(tester, GstClass.goods);
    expect(find.byKey(const ValueKey('gst-rate-replaces')), findsNothing);

    // Back from October 2026 to the default goods row of 22 Sep 2025.
    await tester.tap(find.text('Effective from'));
    await settle(tester);
    for (var i = 0; i < 13; i++) {
      await tester.tap(find.byTooltip('Previous month'));
      await settle(tester, frames: 8);
    }
    await tester.tap(find.text('22'));
    await settle(tester, frames: 2);
    await tester.tap(find.text('OK'));
    await settle(tester);
    final goodsFrom = DateTime.utc(2025, 9, 22);
    expect(
      find.text(
        MobileStrings.gstRateReplaces('5%  ·  ITC', AppFormat.date(goodsFrom)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the cosmetic toggle at 01:00 IST dates the change today in '
      "India and keeps the previous day's row", (tester) async {
    // 5% from 24 Oct, set that afternoon; then back to 18% at 01:00 IST on
    // 25 Oct, while UTC still reads 24 Oct.
    final yesterday = DateTime.utc(2026, 10, 24);
    await env.repos.clinics.setGstRate(
      testCtx,
      cosmetic(5, yesterday, itc: false),
    );
    now = DateTime.utc(2026, 10, 24, 19, 30);
    await openPage(tester);
    expect(badge(tester, GstClass.cosmeticTaxable), '5%');

    await tapOption(tester, '18% with ITC');
    expect(badge(tester, GstClass.cosmeticTaxable), '18%');
    expect(toggle(tester), {CosmeticGstOption.standard18});
    expect(rowsIn(GstClass.cosmeticTaxable, from: today), findsOneWidget);
    expect(rowsIn(GstClass.cosmeticTaxable, from: yesterday), findsOneWidget);
    expect(await storedCosmetic(), [
      (18, true, epoch),
      (5, false, yesterday),
      (18, true, today),
    ]);
    expect(await charged(), (18, 18));
  });

  testWidgets("the toggle and Add rate replace each other's row all day in "
      'India', (tester) async {
    // The clock reads local time, as DateTime.now() does. Whatever the
    // machine's zone, each moment below is 25 Oct in India.
    final opensOnToday = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(AppFormat.date(DateTime(2026, 10, 25))),
    );
    final replaces = find.byKey(const ValueKey('gst-rate-replaces'));

    now = DateTime.utc(2026, 10, 24, 19).toLocal(); // 00:30 IST
    await openPage(tester);
    await addRate(tester, GstClass.cosmeticTaxable, '12');
    expect(opensOnToday, findsOneWidget);
    expect(replaces, findsNothing);
    await saveRate(tester);
    expect(badge(tester, GstClass.cosmeticTaxable), '12%');
    expect(await storedCosmetic(), [(18, true, epoch), (12, true, today)]);

    now = DateTime.utc(2026, 10, 24, 23).toLocal(); // 04:30 IST
    await tapOption(tester, '5% no ITC');
    expect(badge(tester, GstClass.cosmeticTaxable), '5%');
    expect(await storedCosmetic(), [(18, true, epoch), (5, false, today)]);

    now = DateTime.utc(2026, 10, 25, 18).toLocal(); // 23:30 IST
    await addRate(tester, GstClass.cosmeticTaxable, '28');
    expect(opensOnToday, findsOneWidget);
    expect(
      find.text(
        MobileStrings.gstRateReplaces('5%  ·  no ITC', AppFormat.date(today)),
      ),
      findsOneWidget,
    );
    await saveRate(tester);
    expect(badge(tester, GstClass.cosmeticTaxable), '28%');
    expect(rowsIn(GstClass.cosmeticTaxable), findsNWidgets(2));
    expect(await storedCosmetic(), [(18, true, epoch), (28, true, today)]);
    expect(await charged(), (28, 28));
  });

  testWidgets('exempt health care offers no other rate and is never charged '
      'one', (tester) async {
    // An older build let a clinic save exempt health care at 18%.
    await env.repos.clinics.setSetting(
      testCtx,
      SettingKeys.gstRates,
      gstRatesToJson([
        ...GstRateTable.indiaDefaults().rates,
        GstRate(
          gstClass: GstClass.exemptHealthcare,
          ratePercent: 18,
          inputTaxCreditAllowed: false,
          effectiveFrom: today,
        ),
      ]),
    );
    await openPage(tester);
    expect(
      find.descendant(
        of: card(GstClass.exemptHealthcare),
        matching: find.textContaining('18%'),
      ),
      findsNothing,
    );
    expect(
      find.byKey(
        const ValueKey('gst-add-exemptHealthcare'),
        skipOffstage: false,
      ),
      findsNothing,
    );
    expect(
      find.byKey(
        const ValueKey('gst-add-cosmeticTaxable'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(badge(tester, GstClass.exemptHealthcare), '0%');
  });
}
