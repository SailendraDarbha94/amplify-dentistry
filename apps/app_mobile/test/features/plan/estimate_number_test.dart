import 'dart:io';

import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_documents/testing.dart';
import 'package:ampdent_mobile/features/consent/consent_service.dart';
import 'package:ampdent_mobile/features/plan/plan_estimate_flow.dart';
import 'package:ampdent_mobile/features/plan/plan_model.dart';
import 'package:ampdent_mobile/features/plan/plan_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../feature_test_env.dart';

/// The number on the estimate the patient is given. It is minted when the
/// estimate is issued and is not a draft number: nothing on the page says
/// "DRAFT", and the same number prints every time the estimate is opened.
void main() {
  late FeatureTestEnv env;
  late PlanService service;
  final issued1 = DateTime.utc(2026, 10, 25, 9);
  final issued2 = DateTime.utc(2026, 10, 25, 9, 20);
  final fonts = DocumentFonts.fromFiles(
    Directory('../../packages/documents/assets/fonts'),
  );

  setUp(() async {
    env = await FeatureTestEnv.open();
    service = PlanService(
      plans: env.repos.treatmentPlans,
      chart: env.repos.chart,
      catalog: env.repos.catalog,
      clinics: env.repos.clinics,
      signatures: InMemorySignatureStore(),
      ctx: testCtx,
    );
  });
  tearDown(() => env.close());

  /// A saved plan with one line: a root canal on 36.
  Future<PlanEditor> rootCanal() async {
    final proc = await env.repos.chart.createProcedure(
      testCtx,
      plannedProcedure(),
    );
    final plan = await service.createPlan(
      patientId: testPatientId,
      title: 'Lower left molar',
      now: issued1,
    );
    return service.save(
      PlanEditor(
        plan: plan,
        lines: const [],
      ).addLine(lineFromProcedure(proc, plan: plan)),
      providerId: testDentistId,
      now: issued1,
    );
  }

  /// Version [version] of the plan's estimates, as stored now and as the
  /// plan builder opens it from its list (`openEstimate`).
  Future<EstimatePdf> open(int version, PlanEditor editor) async {
    final all = await env.repos.treatmentPlans.estimatesForPlan(editor.plan.id);
    return estimatePdf(
      patient: (await env.repos.patients.getById(testPatientId))!,
      clinic: (await env.repos.clinics.getClinic(testClinicId))!,
      dentist: (await env.repos.clinics.getMember(testDentistId))!,
      estimate: all.firstWhere((e) => e.version == version),
      fonts: fonts,
      plan: editor.plan,
      planLines: editor.lines,
      planEstimates: all,
    );
  }

  /// Everything [pdf] shows the patient: letterhead, body and file name.
  List<String> shown(EstimatePdf pdf) => [
    ...headerText(pdf),
    ...bodyText(pdf),
    pdf.suggestedFileName,
  ];

  test('an estimate issued from the plan prints its own number, and nothing '
      'on it says draft', () async {
    final editor = await rootCanal();
    final v1 = await service.issueEstimate(editor.plan.id, now: issued1);
    expect(v1.number, 'EST-00001');

    final pdf = await open(1, editor);
    expect(pdf.subtitle, startsWith('No. EST-00001  |  v1  |'));
    expect(pdf.suggestedFileName, 'Estimate_EST-00001_v1.pdf');
    expect(pdf.watermark, isNull);
    expect(bodyText(pdf), containsAllInOrder(['Estimate No.: ', 'EST-00001']));
    expect(shown(pdf), everyElement(isNot(contains('DRAFT'))));
  });

  test('the number prints the same after a newer version replaces the '
      'estimate, and the newer version has its own', () async {
    final editor = await rootCanal();
    await service.issueEstimate(editor.plan.id, now: issued1);
    final before = shown(await open(1, editor));

    final v2 = await service.issueEstimate(
      editor.plan.id,
      justification: 'Longer validity',
      now: issued2,
    );
    expect(v2.number, 'EST-00002');
    final replaced = await open(1, editor);
    expect(replaced.watermark, 'SUPERSEDED');
    expect(replaced.subtitle, startsWith('No. EST-00001  |  v1  |'));
    expect(replaced.suggestedFileName, 'Estimate_EST-00001_v1.pdf');
    expect(
      shown(replaced).where((text) => text.contains('EST-')),
      before.where((text) => text.contains('EST-')),
    );
    expect(
      (await open(2, editor)).subtitle,
      startsWith('No. EST-00002  |  v2  |'),
    );
  });

  test('an estimate an older build issued under a draft number still prints '
      'that number', () async {
    final editor = await rootCanal();
    await service.issueEstimate(editor.plan.id, now: issued1);
    // As a build before this one stored it.
    const old = 'DRAFT-EST-202610-DEVI-0001';
    await env.db.customStatement('UPDATE estimates SET number = ?', [old]);
    await service.issueEstimate(
      editor.plan.id,
      justification: 'Longer validity',
      now: issued2,
    );

    final pdf = await open(1, editor);
    expect(pdf.subtitle, startsWith('No. $old  |  v1  |'));
    expect(bodyText(pdf), containsAllInOrder(['Estimate No.: ', old]));
  });
}
