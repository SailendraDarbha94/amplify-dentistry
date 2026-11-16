import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/settings/gst_rates_page.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_env.dart';

/// A clinic created by an older build kept its default GST history and
/// notation on the creating phone only. Every other phone must show those
/// defaults, not an empty history (an edit would then push a history with
/// a single rate) or FDI regardless of the clinic's choice.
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

  test('an unset GST history shows the seeded defaults', () async {
    // A listener keeps the provider running: Riverpod pauses a provider
    // nobody listens to.
    final sub = env.container.listen(gstRatesProvider.future, (_, _) {});
    addTearDown(sub.close);
    final rates = await sub.read();
    expect(rates.map((r) => r.gstClass).toSet(), GstClass.values.toSet());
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
