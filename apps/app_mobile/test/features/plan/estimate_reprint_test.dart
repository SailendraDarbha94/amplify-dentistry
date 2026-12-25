import 'dart:io';
import 'dart:typed_data';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_documents/testing.dart';
import 'package:ampdent_mobile/features/plan/plan_estimate_flow.dart';
import 'package:ampdent_mobile/features/plan/plan_model.dart';
import 'package:ampdent_mobile/features/plan/plan_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../feature_test_env.dart';

/// An estimate is the document the patient was given: whichever version is
/// opened from the plan builder, it prints the lines, prices and GST it was
/// issued with, whatever has happened to the plan since.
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
  List<String> lineCells(EstimatePdf pdf) {
    final text = bodyText(pdf);
    return text.sublist(
      text.indexOf('Lower left molar') + 1,
      text.indexOf('Subtotal'),
    );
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

  Matcher mentionsNone(List<String> words) => everyElement(
    predicate<String>(
      (text) => !words.any(text.contains),
      'mentions none of $words',
    ),
  );

  test('version 1 still prints its own lines after the plan changes and '
      'version 2 is issued; version 2 prints the new ones', () async {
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
    expect(
      bodyText(fresh),
      containsAll([
        'Phase 1: Pain relief',
        'Phase 2: Restoration',
        'Alternative options',
        'Crown material',
        'Porcelain-fused-to-metal crown\nMetal-ceramic cap',
        '₹15,000.00',
      ]),
    );

    // The plan changes: the root canal costs more, the zirconia crown goes
    // and the metal-ceramic one takes its place, a cleaning and a whitening
    // (cosmetic, GST 18%) are added.
    final rootCanal = editor.lines.firstWhere((l) => l.code == 'RCT-MOL');
    final zirconia = editor.lines.firstWhere((l) => l.code == 'CRN-ZIR');
    final metalCeramic = editor.lines.firstWhere((l) => l.code == 'CRN-PFM');
    editor = editor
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
    editor = await service.save(editor, providerId: testDentistId, now: now);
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

    // Version 1, opened now with the plan as it is today.
    final old = await open(stored, editor);
    expect(old.groupedByPlan, isFalse);
    expect(old.watermark, 'SUPERSEDED');
    expect(lineCells(old), ownTable(v1));
    expect(lineCells(old), containsAll(['5,000.00', '10,000.00']));
    final oldText = bodyText(old);
    expect(oldText, containsAll(['Estimated total', '₹15,000.00']));
    expect(
      oldText,
      mentionsNone([
        '6,500',
        'Metal-ceramic',
        'cleaning',
        'whitening',
        'GST',
        'Taxable',
        '22,140',
        'Phase',
        'Alternative',
      ]),
    );
    expect(old.supplierGstin, isNull);
    expect(headerText(old), mentionsNone(['GSTIN']));
    expect((await old.build()).take(4), '%PDF'.codeUnits);

    // Version 2 prints the plan it was issued from, grouped.
    final latest = await open(v2, editor);
    expect(latest.groupedByPlan, isTrue);
    final latestText = bodyText(latest);
    expect(
      latestText,
      containsAll([
        'Phase 1: Pain relief',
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
    expect(latestText, mentionsNone(['Zirconia', 'Alternative options']));
    expect(headerText(latest), contains('GSTIN: 36ABCDE1234F1Z5'));
    expect((await latest.build()).take(4), '%PDF'.codeUnits);
  });

  test(
    'an unsaved edit in the builder does not reach an open estimate',
    () async {
      final editor = await rootCanalAndCrown();
      final v1 = await service.issueEstimate(editor.plan.id, now: now);
      final rootCanal = editor.lines.firstWhere((l) => l.code == 'RCT-MOL');
      final edited = editor.updateLine(
        lineWith(rootCanal, unitFee: const Money.rupees(9900)),
      );
      expect(edited.dirty, isTrue);

      final pdf = await open(v1, edited);
      expect(pdf.groupedByPlan, isFalse);
      expect(lineCells(pdf), ownTable(v1));
      expect(bodyText(pdf), mentionsNone(['9,900']));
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

    // Opened from the plan it belongs to, whose lines an accepted plan
    // keeps.
    final accepted = (await service.load(editor.plan.id))!;
    expect(accepted.plan.status, TreatmentPlanStatus.superseded);
    final pdf = await open(v1, accepted);
    expect(pdf.groupedByPlan, isTrue);
    expect(
      bodyText(pdf),
      containsAll(['Phase 2: Restoration', 'Alternative options', '5,000.00']),
    );
    expect(bodyText(pdf), mentionsNone(['7,000']));

    // The revision is another plan: its lines are never this estimate's.
    final other = await open(v1, revised);
    expect(other.groupedByPlan, isFalse);
    expect(bodyText(other), mentionsNone(['7,000', 'Phase']));
  });
}
