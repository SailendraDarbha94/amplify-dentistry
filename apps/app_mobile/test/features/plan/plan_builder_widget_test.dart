import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/consent/consent_service.dart';
import 'package:ampdent_mobile/features/plan/plan_accept_sheet.dart';
import 'package:ampdent_mobile/features/plan/plan_model.dart';
import 'package:ampdent_mobile/features/plan/plan_phase_section.dart';
import 'package:ampdent_mobile/features/plan/plan_providers.dart';
import 'package:ampdent_mobile/features/plan/plan_service.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../feature_test_env.dart';

void main() {
  late FeatureTestEnv env;

  setUp(() async {
    env = await FeatureTestEnv.open();
    await env.repos.chart.createProcedure(testCtx, plannedProcedure());
  });
  tearDown(() => env.close());

  Future<void> openMenu(WidgetTester tester, String item) async {
    await tester.tap(find.byKey(const ValueKey('plan-menu')));
    await settle(tester);
    await tester.tap(find.byKey(ValueKey(item)));
    await settle(tester, frames: 10);
  }

  /// Scrolls the accept sheet until [key] is built and visible.
  Future<Finder> inSheet(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.scrollUntilVisible(
      finder,
      80,
      scrollable: find
          .descendant(
            of: find.byType(PlanAcceptSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await settle(tester, frames: 2);
    return finder;
  }

  testWidgets('line GST labels follow a rate changed while the plan is open', (
    tester,
  ) async {
    final plan = await env.container
        .read(planServiceProvider)
        .createPlan(patientId: testPatientId, now: testNow);
    final whitening = (await env.repos.catalog.byCode(
      testClinicId,
      'WHITENING-OFFICE',
    ))!;
    await env.repos.treatmentPlans.savePlan(testCtx, plan, [
      lineFromCatalogItem(whitening, plan: plan),
    ]);
    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/plan/${plan.id}');
    await settle(tester, frames: 12);
    expect(find.textContaining('Cosmetic, GST 18%'), findsOneWidget);

    await env.repos.clinics.setGstRate(
      testCtx,
      GstRate(
        gstClass: GstClass.cosmeticTaxable,
        ratePercent: 5,
        inputTaxCreditAllowed: false,
        effectiveFrom: DateTime.utc(testNow.year, testNow.month, testNow.day),
      ),
    );
    await settle(tester);
    expect(find.textContaining('Cosmetic, GST 5%'), findsOneWidget);
    expect(find.textContaining(PlanStrings.preTaxEstimate), findsOneWidget);
    expect(find.textContaining('not GST registered'), findsNothing);
    expect(
      env.container
          .read(gstRateTableProvider)
          .requireValue
          .rateFor(GstClass.cosmeticTaxable, at: testNow)
          .ratePercent,
      5,
    );
  });

  testWidgets('a line whose class has no rate in force yet shows no rate '
      'instead of failing', (tester) async {
    // A history an older build left with goods only from a later date.
    await env.repos.clinics.setSetting(
      testCtx,
      SettingKeys.gstRates,
      gstRatesToJson([
        for (final r in GstRateTable.indiaDefaults().rates)
          if (r.gstClass != GstClass.goods) r,
        GstRate(
          gstClass: GstClass.goods,
          ratePercent: 5,
          inputTaxCreditAllowed: true,
          effectiveFrom: DateTime.utc(testNow.year + 1),
        ),
      ]),
    );
    final plan = await env.container
        .read(planServiceProvider)
        .createPlan(patientId: testPatientId, now: testNow);
    final kit = (await env.repos.catalog.byCode(
      testClinicId,
      'GOODS-BRUSH-KIT',
    ))!;
    await env.repos.treatmentPlans.savePlan(testCtx, plan, [
      lineFromCatalogItem(kit, plan: plan),
    ]);
    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/plan/${plan.id}');
    await settle(tester, frames: 12);
    expect(tester.takeException(), isNull);
    expect(find.byType(PlanLineTile), findsOneWidget);
    // The class alone: neither a rate nor `no GST`.
    expect(find.textContaining(RegExp(r'\|  Goods$')), findsOneWidget);
  });

  testWidgets('once the clinic registers, the plan flags its tax-free '
      'estimate and suggests the reason for v2', (tester) async {
    await env.close();
    env = await FeatureTestEnv.open(gstRegistered: false);
    final service = env.container.read(planServiceProvider);
    final plan = await service.createPlan(
      patientId: testPatientId,
      now: testNow,
    );
    final whitening = (await env.repos.catalog.byCode(
      testClinicId,
      'WHITENING-OFFICE',
    ))!;
    await service.save(
      PlanEditor(
        plan: plan,
        lines: const [],
      ).addLine(lineFromCatalogItem(whitening, plan: plan)),
      providerId: testDentistId,
      now: testNow,
    );
    await service.issueEstimate(plan.id, now: testNow);
    await env.repos.clinics.updateClinic(testCtx, testClinic());

    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/plan/${plan.id}');
    await settle(tester, frames: 12);
    final rise = AppFormat.money(whitening.defaultFee.percent(18));
    expect(find.text(PlanStrings.gstRoseSince(1, rise)), findsOneWidget);

    await openMenu(tester, 'plan-menu-estimate');
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('estimate-justification')),
    );
    expect(field.controller!.text, PlanStrings.gstRegisteredReason);
  });

  testWidgets('an unregistered clinic plans without GST', (tester) async {
    await env.close();
    env = await FeatureTestEnv.open(gstRegistered: false);
    final plan = await env.container
        .read(planServiceProvider)
        .createPlan(patientId: testPatientId, now: testNow);
    final whitening = (await env.repos.catalog.byCode(
      testClinicId,
      'WHITENING-OFFICE',
    ))!;
    await env.repos.treatmentPlans.savePlan(testCtx, plan, [
      lineFromCatalogItem(whitening, plan: plan),
    ]);
    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/plan/${plan.id}');
    await settle(tester, frames: 12);
    expect(find.textContaining('Cosmetic, no GST'), findsOneWidget);
    expect(find.textContaining('Cosmetic, GST'), findsNothing);
    expect(find.textContaining(PlanStrings.estimateWithoutGst), findsOneWidget);
    expect(find.textContaining('Pre-tax'), findsNothing);
    // The accept sheet calls the total what it is: not pre-tax.
    await openMenu(tester, 'plan-menu-accept');
    expect(find.textContaining('procedures, '), findsOneWidget);
    expect(find.textContaining('(pre-tax)'), findsNothing);
  });

  testWidgets(
    'builds a plan from a planned procedure, warns on fee, presents and '
    'accepts with a signature',
    (tester) async {
      await env.pumpApp(tester);
      await env.go(tester, '/patients/$testPatientId/plan');
      expect(find.byKey(const ValueKey('plan-new')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('plan-new')));
      await settle(tester, frames: 12);
      expect(env.location, startsWith('/patients/$testPatientId/plan/'));
      expect(find.byKey(const ValueKey('funnel-presented')), findsOneWidget);

      // Pull the planned RCT from the chart into phase 1.
      await tester.tap(find.byKey(const ValueKey('plan-add-line')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('plan-proc-proc-rct')));
      await settle(tester);
      expect(find.byType(PlanLineTile), findsOneWidget);

      // Fee below the catalogue minimum shows a warning but is allowed.
      await tester.tap(find.byType(PlanLineTile));
      await settle(tester);
      await tester.enterText(find.byKey(const ValueKey('line-fee')), '100');
      await settle(tester, frames: 2);
      expect(find.byKey(const ValueKey('line-fee-warning')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('line-fee')), '6000');
      await settle(tester, frames: 2);
      expect(find.byKey(const ValueKey('line-fee-warning')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('line-save')));
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('plan-save')));
      await settle(tester, frames: 12);
      final plan = (await env.repos.treatmentPlans.activePlan(testPatientId))!;
      final lines = await env.repos.treatmentPlans.linesForPlan(plan.id);
      expect(lines, hasLength(1));
      expect(lines.single.procedureId, 'proc-rct');
      expect(lines.single.unitFee, const Money.rupees(6000));
      final proc = await env.repos.chart.getProcedure('proc-rct');
      expect(proc!.planId, plan.id);
      expect(proc.fee, const Money.rupees(6000));

      await openMenu(tester, 'plan-menu-present');
      final presented = await env.repos.treatmentPlans.getPlan(plan.id);
      expect(presented!.presentedAt, isNotNull);
      expect(find.textContaining('Presented'), findsWidgets);

      await openMenu(tester, 'plan-menu-accept');
      expect(find.textContaining('(pre-tax)'), findsOneWidget);
      // No estimate was issued: the sheet says so and the confirm button
      // stays disabled until the patient's refusal is recorded.
      expect(
        find.byKey(const ValueKey('accept-estimate-missing')),
        findsOneWidget,
      );
      await tester.drag(
        await inSheet(tester, 'accept-signature'),
        const Offset(80, 20),
      );
      await settle(tester, frames: 2);
      expect(
        tester
            .widget<BigActionButton>(await inSheet(tester, 'accept-confirm'))
            .onPressed,
        isNull,
      );
      await tester.tap(await inSheet(tester, 'accept-estimate-declined'));
      await settle(tester, frames: 2);
      await tester.enterText(
        await inSheet(tester, 'accept-estimate-declined-reason'),
        'Wants to start today, declined the paper estimate',
      );
      await settle(tester, frames: 2);
      await tester.tap(await inSheet(tester, 'accept-confirm'));
      await settle(tester, frames: 15);

      final accepted = await env.repos.treatmentPlans.getPlan(plan.id);
      expect(accepted!.isAccepted, isTrue);
      expect(accepted.acceptedSignatureHash, hasLength(64));
      final acceptedProc = await env.repos.chart.getProcedure('proc-rct');
      expect(acceptedProc!.status, ProcedureStatus.accepted);
      expect(find.byKey(const ValueKey('plan-frozen-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('plan-save')), findsNothing);
    },
  );

  testWidgets('the button at the bottom leads from saved to estimate to '
      'signature', (tester) async {
    Finder key(String k) => find.byKey(ValueKey(k));
    final service = env.container.read(planServiceProvider);
    final plan = await service.createPlan(
      patientId: testPatientId,
      now: testNow,
    );
    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/plan/${plan.id}');
    await settle(tester, frames: 12);
    // An empty plan has no next step.
    expect(tester.widget<ButtonStyleButton>(key('plan-save')).enabled, isFalse);

    await tester.tap(key('plan-add-line'));
    await settle(tester);
    await tester.tap(key('plan-proc-proc-rct'));
    await settle(tester);
    expect(key('plan-next-estimate'), findsNothing, reason: 'not saved yet');
    await tester.tap(key('plan-save'));
    await settle(tester, frames: 12);

    await tester.tap(key('plan-next-estimate'));
    await settle(tester, frames: 12);
    expect(
      await env.repos.treatmentPlans.estimatesForPlan(plan.id),
      hasLength(1),
    );
    // Back from the estimate's preview.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester, frames: 12);

    // A line changed: that estimate no longer is the plan.
    await tester.tap(find.byType(PlanLineTile));
    await settle(tester);
    await tester.enterText(key('line-fee'), '6500');
    await tester.tap(key('line-save'));
    await settle(tester);
    expect(key('plan-next-accept'), findsNothing);
    await tester.tap(key('plan-save'));
    await settle(tester, frames: 12);
    expect(key('plan-next-accept'), findsNothing);
    expect(find.text(PlanStrings.createEstimateVersion(2)), findsOneWidget);

    await service.issueEstimate(
      plan.id,
      justification: 'Fee corrected',
      now: testNow,
    );
    env.container.invalidate(planEstimatesProvider(plan.id));
    await settle(tester, frames: 12);
    await tester.tap(key('plan-next-accept'));
    await settle(tester, frames: 8);
    expect(await inSheet(tester, 'accept-signature'), findsOneWidget);
    expect(key('accept-estimate-missing'), findsNothing);
  });

  testWidgets('estimate v2 asks for a justification and refuses a blank one', (
    tester,
  ) async {
    final service = PlanService(
      plans: env.repos.treatmentPlans,
      chart: env.repos.chart,
      catalog: env.repos.catalog,
      clinics: env.repos.clinics,
      signatures: InMemorySignatureStore(),
      ctx: testCtx,
    );
    final plan = await service.createPlan(
      patientId: testPatientId,
      now: testNow,
    );
    final proc = (await env.repos.chart.getProcedure('proc-rct'))!;
    final editor = (await service.load(plan.id))!
        .addLine(lineFromProcedure(proc, plan: plan));
    await service.save(editor, providerId: testDentistId, now: testNow);
    await service.issueEstimate(plan.id, now: testNow);

    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/plan/${plan.id}');
    await settle(tester, frames: 10);
    await openMenu(tester, 'plan-menu-estimate');
    expect(
      find.byKey(const ValueKey('estimate-justification')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('estimate-issue')));
    await settle(tester, frames: 10);
    expect(
      find.text('A revised estimate needs a justification'),
      findsOneWidget,
    );
    expect(
      await env.repos.treatmentPlans.estimatesForPlan(plan.id),
      hasLength(1),
    );

    await openMenu(tester, 'plan-menu-estimate');
    await tester.enterText(
      find.byKey(const ValueKey('estimate-justification')),
      'Crown added after discussion',
    );
    await tester.tap(find.byKey(const ValueKey('estimate-issue')));
    await settle(tester, frames: 10);
    final estimates = await env.repos.treatmentPlans.estimatesForPlan(plan.id);
    expect(estimates, hasLength(2));
    expect(estimates.last.version, 2);
    expect(estimates.last.justification, 'Crown added after discussion');
  });

  group('while the plan is open, another phone', () {
    late PlanService service;
    late TreatmentPlan plan;
    late Estimate first;

    /// Opens a plan with one line and an issued estimate.
    Future<void> openPlan(WidgetTester tester) async {
      service = env.container.read(planServiceProvider);
      plan = await service.createPlan(patientId: testPatientId, now: testNow);
      final proc = (await env.repos.chart.getProcedure('proc-rct'))!;
      await service.save(
        (await service.load(plan.id))!
            .addLine(lineFromProcedure(proc, plan: plan)),
        providerId: testDentistId,
        now: testNow,
      );
      first = await service.issueEstimate(plan.id, now: testNow);
      await env.pumpApp(tester);
      await env.go(tester, '/patients/$testPatientId/plan/${plan.id}');
      await settle(tester, frames: 12);
    }

    /// The next version, as if it had arrived by sync.
    Future<Estimate> secondArrives() => service.issueEstimate(
      plan.id,
      justification: 'Longer validity',
      now: testNow,
    );

    testWidgets('issued an estimate: the list shows it', (tester) async {
      await openPlan(tester);
      final second = await secondArrives();
      await openMenu(tester, 'plan-menu-estimates');
      for (final e in [first, second]) {
        expect(find.byKey(ValueKey('estimate-row-${e.id}')), findsOneWidget);
      }
    });

    testWidgets('issued an estimate during the signature: it is not taken '
        'for the one signed', (tester) async {
      await openPlan(tester);
      await openMenu(tester, 'plan-menu-accept');
      await tester.drag(
        await inSheet(tester, 'accept-signature'),
        const Offset(80, 20),
      );
      await settle(tester, frames: 2);
      final second = await secondArrives();
      await tester.tap(await inSheet(tester, 'accept-confirm'));
      await settle(tester, frames: 15);
      expect(
        find.text(PlanStrings.estimateArrivedWhileSigning),
        findsOneWidget,
      );
      var stored = await env.repos.treatmentPlans.getPlan(plan.id);
      expect(stored!.isAccepted, isFalse);

      await openMenu(tester, 'plan-menu-accept');
      await tester.drag(
        await inSheet(tester, 'accept-signature'),
        const Offset(80, 20),
      );
      await settle(tester, frames: 2);
      await tester.tap(await inSheet(tester, 'accept-confirm'));
      await settle(tester, frames: 15);
      stored = await env.repos.treatmentPlans.getPlan(plan.id);
      expect(stored!.acceptedEstimateId, second.id);
    });
  });
}
