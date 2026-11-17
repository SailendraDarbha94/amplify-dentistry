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
void main() {
  late AppTestEnv env;

  // 17:30 IST: the same calendar date in UTC and in India.
  final pinned = DateTime.utc(2026, 10, 25, 12);
  final today = DateTime.utc(2026, 10, 25);
  final epoch = DateTime.utc(2017, 7, 1);

  setUp(() async {
    env = await AppTestEnv.open(
      overrides: [clockProvider.overrideWithValue(() => pinned)],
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
      stored.rateFor(GstClass.cosmeticTaxable, at: pinned).ratePercent,
      shared.rateFor(GstClass.cosmeticTaxable, at: pinned).ratePercent,
    );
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
    final stored = gstRatesFromJson(
      (await env.repos.clinics.getSetting(testClinicId, SettingKeys.gstRates))!,
    );
    expect(
      [
        for (final r in stored)
          if (r.gstClass == GstClass.cosmeticTaxable)
            (r.ratePercent, r.inputTaxCreditAllowed, r.effectiveFrom),
      ],
      [(18, true, epoch), (5, false, today)],
    );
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
    final add = find.byKey(const ValueKey('gst-add-goods'));
    Future<void> addGoods(String percent) async {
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
      await tester.enterText(
        find.byKey(const ValueKey('gst-rate-percent')),
        percent,
      );
      await settle(tester, frames: 2);
    }

    // Another class's row on the same day is not the one replaced.
    await tapOption(tester, '5% no ITC');
    await addGoods('12');
    expect(find.byKey(const ValueKey('gst-rate-replaces')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('gst-rate-save')));
    await settle(tester);
    expect(badge(tester, GstClass.goods), '12%');

    await addGoods('18');
    expect(
      find.text(
        MobileStrings.gstRateReplaces('12%  ·  ITC', AppFormat.date(today)),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('gst-rate-save')));
    await settle(tester);
    expect(badge(tester, GstClass.goods), '18%');
    expect(rowsIn(GstClass.goods, from: today), findsOneWidget);
    final stored = await env.repos.clinics.loadGstRateTable(testClinicId);
    expect(stored.rateFor(GstClass.goods, at: pinned).ratePercent, 18);
  });

  testWidgets('the Add rate dialog names the row of the date picked', (
    tester,
  ) async {
    await openPage(tester);
    final add = find.byKey(const ValueKey('gst-add-goods'));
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
