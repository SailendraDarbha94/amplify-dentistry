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

/// An estimate is the document the patient was given: whichever version is
/// opened from the plan builder, it prints the lines, prices and GST it was
/// issued with, laid out as it was (phases, alternatives), whatever has
/// happened to the plan since.
void main() {
  late FeatureTestEnv env;
  late PlanService service;
  final now = DateTime.utc(2026, 10, 25, 9);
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

  Future<CatalogItem> item(String code) async =>
      (await env.repos.catalog.byCode(testClinicId, code))!;

  /// A saved plan: a root canal on 36 at Rs 5,000 in the first phase, a
  /// zirconia crown at Rs 10,000 in the second, and a metal-ceramic crown
  /// at Rs 5,000 as its alternative.
  Future<PlanEditor> rootCanalAndCrown() async {
    final proc = await env.repos.chart.createProcedure(
      testCtx,
      plannedProcedure(),
    );
    final plan = await service.createPlan(
      patientId: testPatientId,
      title: 'Lower left molar',
      now: now,
    );
    final tooth = ToothId.parse('36');
    var editor = PlanEditor(plan: plan, lines: const [])
        .addLine(lineFromProcedure(proc, plan: plan))
        .addLine(
          lineFromCatalogItem(
            await item('CRN-ZIR'),
            plan: plan,
            tooth: tooth,
            phaseIndex: 1,
          ),
        )
        .addLine(
          lineFromCatalogItem(
            await item('CRN-PFM'),
            plan: plan,
            tooth: tooth,
            phaseIndex: 1,
          ),
        );
    editor = editor
        .setAlternative(
          editor.lines.last.id,
          alternative: true,
          group: 'Crown material',
        )
        .renamePhase(0, 'Pain relief')
        .renamePhase(1, 'Restoration');
    return service.save(editor, providerId: testDentistId, now: now);
  }

  /// [estimate] as the plan builder opens it from its estimates list: with
  /// the editor's plan and lines as they are now (`openEstimate`).
  Future<EstimatePdf> open(Estimate estimate, PlanEditor editor) async =>
      estimatePdf(
        patient: (await env.repos.patients.getById(testPatientId))!,
        clinic: (await env.repos.clinics.getClinic(testClinicId))!,
        dentist: (await env.repos.clinics.getMember(testDentistId))!,
        estimate: estimate,
        fonts: fonts,
        plan: editor.plan,
        planLines: editor.lines,
      );

  /// The printed cells of the line tables: everything between the info
  /// columns (which end with the plan title) and the totals.
  List<String> lineCells(EstimatePdf pdf, {String title = 'Lower left molar'}) {
    final text = bodyText(pdf);
    return text.sublist(text.indexOf(title) + 1, text.indexOf('Subtotal'));
  }

  /// The flat table of [estimate]'s own lines, cell by cell.
  List<String> ownTable(Estimate estimate) => [
    '#', 'Description', 'Tooth', 'Qty', 'Fee', 'Discount', 'Total', //
    for (final (i, l) in estimate.lines.indexed) ...[
      '${i + 1}',
      l.description,
      l.tooth?.fdi ?? '-',
      '${l.quantity}',
      l.unitFee.format(symbol: false),
      l.discount.isZero ? '-' : l.discount.format(symbol: false),
      l.lineTotal.format(symbol: false),
    ],
  ];

  /// [text] with the status cell of an issued estimate reading [status].
  List<String> withStatus(List<String> text, String status) => [
    for (final cell in text) cell == 'Issued' ? status : cell,
  ];

  Matcher mentionsNone(List<String> words) => everyElement(
    predicate<String>(
      (text) => !words.any(text.contains),
      'mentions none of $words',
    ),
  );

  /// Changes the saved plan the way a second version needs: the plan and
  /// its first phase are renamed, the root canal costs more, the zirconia
  /// crown goes and the metal-ceramic one takes its place, a cleaning and a
  /// whitening (cosmetic, GST 18%) are added.
  Future<PlanEditor> changePlan(PlanEditor editor) async {
    final rootCanal = editor.lines.firstWhere((l) => l.code == 'RCT-MOL');
    final zirconia = editor.lines.firstWhere((l) => l.code == 'CRN-ZIR');
    final metalCeramic = editor.lines.firstWhere((l) => l.code == 'CRN-PFM');
    final changed = editor
        .setTitle('Lower left molar, second plan')
        .renamePhase(0, 'Emergency')
        .updateLine(lineWith(rootCanal, unitFee: const Money.rupees(6500)))
        .removeLine(zirconia.id)
        .setAlternative(metalCeramic.id, alternative: false)
        .addLine(
          lineFromCatalogItem(await item('SCALING-ADULT'), plan: editor.plan),
        )
        .addLine(
          lineFromCatalogItem(
            await item('WHITENING-OFFICE'),
            plan: editor.plan,
            phaseIndex: 1,
          ),
        );
    return service.save(changed, providerId: testDentistId, now: now);
  }

  /// What only version 2 and the changed plan say.
  const sinceVersion1 = [
    'second plan',
    'Emergency',
    '6,500',
    'cleaning',
    'whitening',
    'GST',
    'Taxable',
    '22,140',
  ];

  test('version 1 still prints its own lines, phases and alternative after '
      'the plan changes and version 2 is issued; version 2 prints the new '
      'ones', () async {
    var editor = await rootCanalAndCrown();
    final v1 = await service.issueEstimate(editor.plan.id, now: now);
    expect(
      [for (final l in v1.lines) (l.description, l.unitFee)],
      const [
        ('Root canal treatment, molar (tooth 36)', Money.rupees(5000)),
        ('Zirconia cap (tooth 36)', Money.rupees(10000)),
      ],
    );
    expect(v1.taxTotal, const Money.zero());
    expect(v1.grandTotal, const Money.rupees(15000));

    // The latest estimate on an unchanged plan: grouped by phase, with the
    // alternative, as before.
    final fresh = await open(v1, editor);
    expect(fresh.groupedByPlan, isTrue);
    final freshText = bodyText(fresh);
    expect(
      freshText,
      containsAll([
        'Lower left molar',
        'Phase 1: Pain relief',
        'Phase 2: Restoration',
        'Alternative options',
        'Crown material',
        'RCT-MOL',
        'CRN-ZIR',
        'CRN-PFM',
        'Porcelain-fused-to-metal crown\nMetal-ceramic cap',
        'Phase subtotal: ₹5,000.00',
        'Phase subtotal: ₹10,000.00',
        '₹15,000.00',
      ]),
    );
    final freshHeader = headerText(fresh);

    editor = await changePlan(editor);
    final v2 = await service.issueEstimate(
      editor.plan.id,
      justification: 'Crown material changed; cleaning and whitening added',
      now: now,
    );
    expect(v2.version, 2);
    expect(v2.taxTotal, const Money.rupees(1440));
    expect(v2.grandTotal, const Money.rupees(22140));

    // The stored version 1 is the row that was issued; only its status
    // moved on.
    final stored = (await env.repos.treatmentPlans.getEstimate(v1.id))!;
    expect(stored.toJson(), {...v1.toJson(), 'status': 'superseded'});

    // Version 1, opened now with the plan as it is today: the page it was
    // when it was issued, cell for cell, marked superseded.
    final old = await open(stored, editor);
    expect(old.groupedByPlan, isTrue);
    expect(old.watermark, 'SUPERSEDED');
    final oldText = bodyText(old);
    expect(oldText, withStatus(freshText, 'Superseded'));
    expect(oldText, mentionsNone(sinceVersion1));
    expect(old.supplierGstin, isNull);
    expect(headerText(old), freshHeader);
    expect(headerText(old), mentionsNone(['GSTIN']));
    expect((await old.build()).take(4), '%PDF'.codeUnits);

    // Version 2 prints the plan it was issued from.
    final latest = await open(v2, editor);
    expect(latest.groupedByPlan, isTrue);
    final latestText = bodyText(latest);
    expect(
      latestText,
      containsAll([
        'Lower left molar, second plan',
        'Phase 1: Emergency',
        'Phase 2: Restoration',
        '6,500.00',
        'Porcelain-fused-to-metal crown\nMetal-ceramic cap',
        'Scaling and polishing (adult)\nTeeth cleaning',
        'Teeth whitening, in-office\nTeeth whitening at the clinic',
        'Taxable',
        'GST',
        '₹1,440.00',
        '₹22,140.00',
      ]),
    );
    expect(
      latestText,
      mentionsNone(['Zirconia', 'Alternative options', 'Pain relief']),
    );
    expect(headerText(latest), contains('GSTIN: 36ABCDE1234F1Z5'));
    expect((await latest.build()).take(4), '%PDF'.codeUnits);

    // A third change does not reach version 2 either.
    final scaling = editor.lines.firstWhere((l) => l.code == 'SCALING-ADULT');
    final again = await service.save(
      editor.removeLine(scaling.id).renamePhase(1, 'Crown'),
      providerId: testDentistId,
      now: now,
    );
    expect(bodyText(await open(v2, again)), latestText);
  });

  test(
    'an unsaved edit in the builder does not reach an open estimate',
    () async {
      final editor = await rootCanalAndCrown();
      final v1 = await service.issueEstimate(editor.plan.id, now: now);
      final asIssued = bodyText(await open(v1, editor));
      final rootCanal = editor.lines.firstWhere((l) => l.code == 'RCT-MOL');
      final edited = editor
          .updateLine(lineWith(rootCanal, unitFee: const Money.rupees(9900)))
          .renamePhase(1, 'Crown');
      expect(edited.dirty, isTrue);

      final pdf = await open(v1, edited);
      expect(pdf.groupedByPlan, isTrue);
      expect(bodyText(pdf), asIssued);
      expect(bodyText(pdf), mentionsNone(['9,900', 'Phase 2: Crown']));
    },
  );

  test('the estimate of an accepted plan keeps its phases and alternatives '
      'after the plan is revised', () async {
    final editor = await rootCanalAndCrown();
    final v1 = await service.issueEstimate(editor.plan.id, now: now);
    await service.accept(
      editor,
      patient: (await env.repos.patients.getById(testPatientId))!,
      signerName: 'Asha Rao',
      relation: SignerRelation.self,
      signaturePng: Uint8List.fromList(List<int>.generate(32, (i) => i)),
      now: now,
    );
    final next = await service.revise(editor.plan.id);
    var revised = (await service.load(next.id))!;
    final rootCanal = revised.lines.firstWhere((l) => l.code == 'RCT-MOL');
    revised = await service.save(
      revised.updateLine(
        lineWith(rootCanal, unitFee: const Money.rupees(7000)),
      ),
      providerId: testDentistId,
      now: now,
    );

    // Opened from the plan it belongs to and from its revision (another
    // plan, with other lines): the same tables either way.
    final accepted = (await service.load(editor.plan.id))!;
    expect(accepted.plan.status, TreatmentPlanStatus.superseded);
    final stored = (await env.repos.treatmentPlans.getEstimate(v1.id))!;
    final pdf = await open(stored, accepted);
    final other = await open(stored, revised);
    for (final opened in [pdf, other]) {
      expect(opened.groupedByPlan, isTrue);
      expect(
        bodyText(opened),
        containsAll([
          'Phase 2: Restoration',
          'Alternative options',
          '5,000.00',
        ]),
      );
      expect(bodyText(opened), mentionsNone(['7,000']));
    }
    expect(lineCells(other), lineCells(pdf));
  });

  test('an estimate issued before plans were stored keeps its phases only '
      'while its plan is unchanged, then lists its own lines', () async {
    var editor = await rootCanalAndCrown();
    final v1 = await service.issueEstimate(editor.plan.id, now: now);
    final withPlan = bodyText(await open(v1, editor));

    // The row as a build before schema v7 left it: no stored plan.
    await env.db.customStatement(
      'UPDATE estimates SET plan_snapshot = NULL WHERE id = ?',
      [v1.id],
    );
    final before = (await env.repos.treatmentPlans.getEstimate(v1.id))!;
    expect(before.planSnapshot, isNull);
    expect(before.toJson(), v1.toJson()..remove('planSnapshot'));

    // Its plan still holds the lines it was issued from: the same page.
    final unchanged = await open(before, editor);
    expect(unchanged.groupedByPlan, isTrue);
    expect(bodyText(unchanged), withPlan);

    // After the plan changes it has only its own lines to print.
    editor = await changePlan(editor);
    final old = await open(before, editor);
    expect(old.groupedByPlan, isFalse);
    expect(
      lineCells(old, title: 'Lower left molar, second plan'),
      ownTable(v1),
    );
    final oldText = bodyText(old);
    expect(oldText, containsAll(['Estimated total', '₹15,000.00']));
    expect(
      oldText,
      mentionsNone([
        ...sinceVersion1.where((w) => w != 'second plan'),
        'Phase',
        'Alternative',
      ]),
    );
  });
}
