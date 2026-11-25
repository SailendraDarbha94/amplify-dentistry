import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_env.dart';

/// A clinic created by an older build kept its default GST history and
/// notation on the creating phone only. Every other phone must show those
/// defaults, not an empty history (an edit would then push a history with
/// a single rate) or FDI regardless of the clinic's choice. The GST table
/// every screen reads must also follow a change at once.
void main() {
  late AppTestEnv env;

  setUp(() async {
    env = await AppTestEnv.open();
    await env.db.customStatement(
      "DELETE FROM settings WHERE setting_key IN ('gst.rates', "
      "'display.notation')",
    );
  });
  tearDown(() => env.close());

  final defaults = gstRatesToJson(GstRateTable.indiaDefaults().rates);

  /// The shared table once it satisfies [ok]. A listener keeps the
  /// provider running meanwhile: Riverpod pauses a provider nobody listens
  /// to. Waits on the condition, not on a count of emissions; the timeout
  /// fires only when the condition never holds.
  Future<GstRateTable> tableWhere(bool Function(GstRateTable table) ok) {
    final done = Completer<GstRateTable>();
    final sub = env.container.listen<AsyncValue<GstRateTable>>(
      gstRateTableProvider,
      (_, next) {
        final table = next.value;
        if (table != null && ok(table) && !done.isCompleted) {
          done.complete(table);
        }
      },
      fireImmediately: true,
    );
    return done.future
        .timeout(const Duration(seconds: 5))
        .whenComplete(sub.close);
  }

  test('an unset GST history shows the seeded defaults', () async {
    final table = await tableWhere((_) => true);
    expect(gstRatesToJson(table.rates), defaults);
  });

  test('an empty GST history shows the seeded defaults', () async {
    await env.repos.clinics.setSetting(testCtx, SettingKeys.gstRates, '[]');
    final table = await tableWhere((_) => true);
    expect(gstRatesToJson(table.rates), defaults);
  });

  test('a one-class GST history shows the defaults for the other classes, '
      'as billing reads it', () async {
    final stored = gstRatesToJson([
      GstRate(
        gstClass: GstClass.cosmeticTaxable,
        ratePercent: 5,
        inputTaxCreditAllowed: false,
        effectiveFrom: DateTime.utc(2026, 10, 25),
      ),
    ]);
    await env.repos.clinics.setSetting(testCtx, SettingKeys.gstRates, stored);
    final table = await tableWhere((_) => true);
    expect({for (final r in table.rates) r.gstClass}, GstClass.values.toSet());
    expect(
      gstRatesToJson(table.rates),
      gstRatesToJson(gstRateTableFromSetting(stored).rates),
    );
    expect(
      gstRatesToJson(table.rates),
      gstRatesToJson(
        (await env.repos.clinics.loadGstRateTable(testClinicId)).rates,
      ),
    );
  });

  test('the shared GST table follows a settings change', () async {
    final at = DateTime.utc(2026, 10, 25, 12);
    // One listener for the whole test, so the provider never pauses.
    final keep = env.container.listen(gstRateTableProvider, (_, _) {});
    addTearDown(keep.close);
    num? cosmetic(GstRateTable t) =>
        t.rateAt(GstClass.cosmeticTaxable, at: at)?.ratePercent;

    await tableWhere((t) => cosmetic(t) == 18);
    await env.repos.clinics.setGstRate(
      testCtx,
      GstRate(
        gstClass: GstClass.cosmeticTaxable,
        ratePercent: 5,
        inputTaxCreditAllowed: false,
        effectiveFrom: DateTime.utc(2026, 10, 25),
      ),
    );
    final table = await tableWhere((t) => cosmetic(t) == 5);
    expect(
      gstRatesToJson(table.rates),
      gstRatesToJson(
        (await env.repos.clinics.loadGstRateTable(testClinicId)).rates,
      ),
    );
  });

  test("an unset notation shows the clinic's default", () async {
    await env.repos.clinics.updateClinic(
      testCtx,
      testClinic().copyWith(defaultNotation: ToothNotation.palmer),
    );
    final sub = env.container.listen(notationSettingProvider.future, (_, _) {});
    addTearDown(sub.close);
    expect(await sub.read(), ToothNotation.palmer);
  });
}
