import 'dart:io';
import 'dart:typed_data';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_documents/testing.dart';
import 'package:ampdent_mobile/features/consent/consent_service.dart';
import 'package:ampdent_mobile/features/plan/plan_estimate_flow.dart';
import 'package:ampdent_mobile/features/plan/plan_model.dart';
import 'package:ampdent_mobile/features/plan/plan_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../feature_test_env.dart';

/// The patient signs one version of the estimate. Only that version prints
/// the signer; every other version of the plan keeps the blank signature
/// line it was issued with.
void main() {
  late FeatureTestEnv env;
  late PlanService service;
  final issued1 = DateTime.utc(2026, 10, 25, 9);
  final issued2 = DateTime.utc(2026, 10, 25, 9, 20);
  final signed = DateTime.utc(2026, 10, 25, 9, 30);
  final later = DateTime.utc(2026, 10, 27, 10);
  final fonts = DocumentFonts.fromFiles(
    Directory('../../packages/documents/assets/fonts'),
  );
  const blankLine = 'Name, relationship and date';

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

  /// A saved plan with one line: a root canal on 36 at Rs 5,000.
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

  /// The patient signs the plan of [editor] at [at]; the plan as stored.
  Future<PlanEditor> accept(
    PlanEditor editor, {
    required DateTime at,
    String? estimateDeclinedReason,
  }) async {
    await service.accept(
      editor,
      patient: (await env.repos.patients.getById(testPatientId))!,
      signerName: 'Asha Rao',
      relation: SignerRelation.self,
      signaturePng: Uint8List.fromList(List<int>.generate(32, (i) => i)),
      estimateDeclinedReason: estimateDeclinedReason,
      now: at,
    );
    return (await service.load(editor.plan.id))!;
  }

  /// Version [version] of the plan's estimates as the plan builder opens it
  /// from its list (`openEstimate`): with the editor's plan and lines and
  /// every estimate of the plan.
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

  void printsTheSigner(EstimatePdf pdf, TreatmentPlan plan) {
    expect(pdf.signedByPatient, isTrue);
    expect(plan.acceptedBySignerName, startsWith('Asha Rao'));
    final text = bodyText(pdf);
    expect(
      text,
      containsAllInOrder([
        'Signed by ${plan.acceptedBySignerName}',
        'on ${formatDateTime(plan.acceptedAt!)}',
      ]),
    );
    expect(text, isNot(contains(blankLine)));
  }

  void printsTheBlankLine(EstimatePdf pdf) {
    expect(pdf.signedByPatient, isFalse);
    final text = bodyText(pdf);
    expect(text, contains(blankLine));
    expect(
      text,
      everyElement(isNot(anyOf(contains('Signed by'), contains('Asha Rao (')))),
    );
  }

  test('after the plan is accepted on version 2, version 1 keeps its blank '
      'signature line and only version 2 prints the signer', () async {
    var editor = await rootCanal();
    await service.issueEstimate(editor.plan.id, now: issued1);
    printsTheBlankLine(await open(1, editor));

    final line = editor.lines.single;
    editor = await service.save(
      editor.updateLine(lineWith(line, unitFee: const Money.rupees(6500))),
      providerId: testDentistId,
      now: issued2,
    );
    await service.issueEstimate(
      editor.plan.id,
      justification: 'Root canal fee revised',
      now: issued2,
    );
    printsTheBlankLine(await open(1, editor));
    printsTheBlankLine(await open(2, editor));

    editor = await accept(editor, at: signed);
    expect(editor.plan.isAccepted, isTrue);

    final v1 = await open(1, editor);
    expect(v1.estimate.status, EstimateStatus.superseded);
    expect(v1.watermark, 'SUPERSEDED');
    printsTheBlankLine(v1);
    expect(bodyText(v1), contains('₹5,000.00'));

    final v2 = await open(2, editor);
    printsTheSigner(v2, editor.plan);
    expect(bodyText(v2), contains('₹6,500.00'));
    expect((await v1.build()).take(4), '%PDF'.codeUnits);
    expect((await v2.build()).take(4), '%PDF'.codeUnits);
  });

  test('a version issued after the signature prints the blank line; the '
      'version the patient signed keeps the signer', () async {
    var editor = await rootCanal();
    await service.issueEstimate(editor.plan.id, now: issued1);
    editor = await accept(editor, at: signed);
    printsTheSigner(await open(1, editor), editor.plan);

    await service.issueEstimate(
      editor.plan.id,
      justification: 'Re-issued before the first sitting',
      now: later,
    );
    final v1 = await open(1, editor);
    expect(v1.estimate.status, EstimateStatus.superseded);
    printsTheSigner(v1, editor.plan);
    printsTheBlankLine(await open(2, editor));
  });

  test('an estimate issued after the plan was accepted without one prints '
      'the blank line', () async {
    var editor = await rootCanal();
    editor = await accept(
      editor,
      at: signed,
      estimateDeclinedReason: 'Did not want a written estimate',
    );
    await service.issueEstimate(editor.plan.id, now: later);
    printsTheBlankLine(await open(1, editor));
  });

  test('a version another phone had issued offline from the same lines does '
      'not take the signature when it arrives', () async {
    var editor = await rootCanal();
    final v1 = await service.issueEstimate(editor.plan.id, now: issued1);
    editor = await accept(editor, at: signed);
    expect(editor.plan.acceptedEstimateId, v1.id);

    // Issued before the signature, but the patient never saw it.
    await service.issueEstimate(
      editor.plan.id,
      justification: 'Longer validity',
      now: issued2,
    );
    printsTheSigner(await open(1, editor), editor.plan);
    printsTheBlankLine(await open(2, editor));
  });
}
