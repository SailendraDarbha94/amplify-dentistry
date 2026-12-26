import 'dart:typed_data';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/consent/consent_service.dart';
import 'package:ampdent_mobile/features/plan/plan_model.dart';
import 'package:ampdent_mobile/features/plan/plan_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../feature_test_env.dart';

/// An estimate that understates today's GST (the clinic registered for GST
/// after it was issued, or a rate rose) must be re-issued, with its reason,
/// before the plan is accepted or its treatment starts (DCI Code 5.7.1).
void main() {
  late FeatureTestEnv env;
  late PlanService service;
  final now = DateTime.utc(2026, 10, 25, 9);
  final today = DateTime.utc(2026, 10, 25);

  Future<void> open({required bool registered}) async {
    env = await FeatureTestEnv.open(gstRegistered: registered);
    service = PlanService(
      plans: env.repos.treatmentPlans,
      chart: env.repos.chart,
      catalog: env.repos.catalog,
      clinics: env.repos.clinics,
      signatures: InMemorySignatureStore(),
      ctx: testCtx,
    );
  }

  tearDown(() => env.close());

  /// A saved plan with an exempt scaling and a cosmetic whitening.
  Future<PlanEditor> plan() async {
    final created = await service.createPlan(
      patientId: testPatientId,
      now: now,
    );
    var editor = PlanEditor(plan: created, lines: const []);
    for (final code in ['SCALING-ADULT', 'WHITENING-OFFICE']) {
      final item = (await env.repos.catalog.byCode(testClinicId, code))!;
      editor = editor.addLine(lineFromCatalogItem(item, plan: created));
    }
    return service.save(editor, providerId: testDentistId, now: now);
  }

  Future<String?> gap(PlanEditor editor) =>
      service.estimateGap(editor.plan, editor.lines, at: now);

  Future<void> setCosmetic(num percent, {required bool itc}) =>
      env.repos.clinics.setGstRate(
        testCtx,
        GstRate(
          gstClass: GstClass.cosmeticTaxable,
          ratePercent: percent,
          inputTaxCreditAllowed: itc,
          effectiveFrom: today,
        ),
      );

  List<num> rates(Estimate e) => [for (final l in e.lines) l.taxRatePercent];

  test('an estimate issued before the clinic registered must be re-issued '
      'before acceptance or treatment', () async {
    await open(registered: false);
    final editor = await plan();
    final v1 = await service.issueEstimate(editor.plan.id, now: now);
    expect(rates(v1), [0, 0]);
    expect(await gap(editor), isNull);
    expect(
      await service.suggestedRevisionReason(editor.plan.id, at: now),
      isNull,
    );

    await env.repos.clinics.updateClinic(testCtx, testClinic());
    expect(await gap(editor), PlanStrings.gstRoseSinceEstimate);
    await expectLater(
      service.ensureEstimateBeforeTreatment(editor.plan.id, at: now),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          PlanStrings.gstRoseSinceEstimate,
        ),
      ),
    );
    final patient = (await env.repos.patients.getById(testPatientId))!;
    await expectLater(
      service.accept(
        editor,
        patient: patient,
        signerName: 'Asha Rao',
        relation: SignerRelation.self,
        signaturePng: Uint8List.fromList(List<int>.generate(32, (i) => i)),
        now: now,
      ),
      throwsA(isA<StateError>()),
    );
    final reason = await service.suggestedRevisionReason(
      editor.plan.id,
      at: now,
    );
    expect(reason, PlanStrings.gstRegisteredReason);

    final v2 = await service.issueEstimate(
      editor.plan.id,
      justification: reason,
      now: now,
    );
    expect(rates(v2), [0, 18]);
    expect(await gap(editor), isNull);
    expect(
      await service.suggestedRevisionReason(editor.plan.id, at: now),
      isNull,
    );
    await service.ensureEstimateBeforeTreatment(editor.plan.id, at: now);
  });

  test(
    'an estimate of a clinic registered all along needs nothing new',
    () async {
      await open(registered: true);
      final editor = await plan();
      final v1 = await service.issueEstimate(editor.plan.id, now: now);
      expect(rates(v1), [0, 18]);
      expect(await gap(editor), isNull);
      expect(
        await service.suggestedRevisionReason(editor.plan.id, at: now),
        isNull,
      );
    },
  );

  test(
    'a raised rate also needs a new estimate; a lowered one does not',
    () async {
      await open(registered: true);
      final editor = await plan();
      await setCosmetic(5, itc: false);
      final v1 = await service.issueEstimate(editor.plan.id, now: now);
      expect(rates(v1), [0, 5]);
      // Back to 18% on the same day.
      await setCosmetic(18, itc: true);
      expect(await gap(editor), PlanStrings.gstRoseSinceEstimate);
      expect(
        await service.suggestedRevisionReason(editor.plan.id, at: now),
        PlanStrings.gstRateRoseReason,
      );

      final v2 = await service.issueEstimate(
        editor.plan.id,
        justification: PlanStrings.gstRateRoseReason,
        now: now,
      );
      expect(rates(v2), [0, 18]);
      await setCosmetic(5, itc: false);
      expect(await gap(editor), isNull);
    },
  );

  test(
    'an unregistered clinic whose GSTIN was cleared needs nothing new',
    () async {
      await open(registered: true);
      final editor = await plan();
      await service.issueEstimate(editor.plan.id, now: now);
      await env.repos.clinics.updateClinic(
        testCtx,
        testClinic(gstRegistered: false),
      );
      expect(await gap(editor), isNull);
    },
  );
}
