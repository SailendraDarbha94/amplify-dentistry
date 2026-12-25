import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_documents/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'fixtures_clinical.dart';

/// The text of the phase and alternative grouping.
const List<String> groupingText = [
  'Phase 1: Pain relief and endodontics',
  'Phase 2: Restoration',
  'Alternative options',
];

/// What [sampleEstimate] froze at issue: each of its own lines as the flat
/// table prints it (number, description, tooth, quantity, fee, discount,
/// total).
const List<String> ownLineCells = [
  '1', 'Root canal (back tooth)', '46', '1', '6,000.00', '-', '6,000.00', //
  '2', 'Tooth cap (zirconia)', '46', '1', '9,000.00', '-', '9,000.00',
];

/// [samplePlanLines] with the line [id] replaced by [change] of it.
List<TreatmentPlanLine> withLine(
  String id,
  TreatmentPlanLine Function(TreatmentPlanLine line) change,
) => [for (final l in samplePlanLines) l.id == id ? change(l) : l];

/// The printed cells of the body's line tables: everything between the
/// info columns and the totals.
List<String> lineCells(EstimatePdf builder) {
  final text = bodyText(builder);
  return text.sublist(
    text.indexOf('Lower right restoration') + 1,
    text.indexOf('Subtotal'),
  );
}

void main() {
  EstimatePdf pdf(
    Estimate estimate, {
    TreatmentPlan? plan,
    List<TreatmentPlanLine>? lines,
    Clinic? on,
  }) => EstimatePdf(
    clinic: on ?? clinic,
    dentist: dentist,
    patient: patient,
    estimate: estimate,
    plan: plan ?? samplePlan,
    planLines: lines ?? samplePlanLines,
    theme: testTheme(),
  );

  test('the plan lines an estimate was issued from print grouped by phase, '
      'with alternatives', () {
    final builder = pdf(sampleEstimate());
    expect(builder.groupedByPlan, isTrue);
    final text = bodyText(builder);
    expect(text, containsAll(groupingText));
    expect(text, contains('PFM crown\nTooth cap (metal-ceramic)'));
    expect(text, contains('Phase subtotal: ₹9,000.00'));
  });

  group('after the plan changes, the estimate prints its own lines', () {
    final changes = <String, List<TreatmentPlanLine>>{
      'a fee': withLine(
        'pl1',
        (l) => l.copyWith(unitFee: const Money.rupees(7500)),
      ),
      'a discount': withLine(
        'pl2',
        (l) => l.copyWith(discount: const Money.rupees(1250)),
      ),
      'a quantity': withLine('pl2', (l) => l.copyWith(quantity: 3)),
      'a GST class': withLine(
        'pl2',
        (l) => l.copyWith(gstClass: GstClass.cosmeticTaxable),
      ),
      'a tooth': withLine('pl1', (l) => l.copyWith(tooth: t('47'))),
      'the phase of a line': withLine('pl2', (l) => l.copyWith(phaseIndex: 0)),
      'an alternative made the plan': withLine(
        'pl3',
        (l) => planLine(
          id: l.id,
          code: l.code,
          name: l.name,
          layman: l.laymanName,
          fee: l.unitFee,
          tooth: l.tooth,
          phase: l.phaseIndex,
        ),
      ),
      'a line added': [...samplePlanLines, plannedScaling],
      'a line removed': samplePlanLines.where((l) => l.id != 'pl2').toList(),
      'an alternative added': [...samplePlanLines, bridgeAlternative],
    };

    for (final MapEntry(key: what, value: lines) in changes.entries) {
      test(what, () async {
        final builder = pdf(sampleEstimate(), lines: lines);
        expect(builder.groupedByPlan, isFalse);
        expect(lineCells(builder), [
          '#', 'Description', 'Tooth', 'Qty', 'Fee', 'Discount', 'Total', //
          ...ownLineCells,
        ]);
        final text = bodyText(builder);
        expect(text, containsAll(['₹15,000.00', 'Estimated total']));
        expect(
          text,
          everyElement(
            isNot(
              anyOf(
                contains('Phase'),
                contains('Alternative'),
                contains('7,500'),
                contains('1,250'),
                contains('Scaling'),
                contains('bridge'),
              ),
            ),
          ),
        );
        expect((await builder.build()).take(4), '%PDF'.codeUnits);
      });
    }
  });

  test('version 1 keeps its lines when the plan now holds version 2\'s', () {
    final v1 = sampleEstimate().copyWith(status: EstimateStatus.superseded);
    final planNow = [
      ...withLine('pl1', (l) => l.copyWith(unitFee: const Money.rupees(7500))),
      plannedScaling,
    ];
    final v2Lines = [
      for (final l in planNow.where((l) => !l.isAlternative))
        EstimateLine(
          description: l.laymanName,
          tooth: l.tooth,
          unitFee: l.unitFee,
          gstClass: l.gstClass,
          lineTotal: l.net,
        ),
    ];
    final v2 = Estimate(
      id: 'est-2',
      clinicId: v1.clinicId,
      patientId: v1.patientId,
      planId: v1.planId,
      version: 2,
      number: v1.number,
      lines: v2Lines,
      subtotal: const Money.rupees(18300),
      discountTotal: const Money.zero(),
      taxTotal: const Money.zero(),
      grandTotal: const Money.rupees(18300),
      issuedAt: now,
      issuedBy: v1.issuedBy,
      justification: 'Scaling added; root canal fee revised',
      status: EstimateStatus.issued,
      planVersion: samplePlan.version,
      planSnapshotHash: computePlanSnapshotHash(samplePlan, planNow),
      createdAt: now,
    );

    final old = pdf(v1, lines: planNow);
    expect(old.groupedByPlan, isFalse);
    expect(old.watermark, 'SUPERSEDED');
    expect(lineCells(old).skip(7), ownLineCells);
    expect(bodyText(old), contains('₹15,000.00'));
    expect(
      bodyText(old),
      everyElement(
        isNot(
          anyOf(contains('7,500'), contains('Scaling'), contains('18,300')),
        ),
      ),
    );

    final latest = pdf(v2, lines: planNow);
    expect(latest.groupedByPlan, isTrue);
    final text = bodyText(latest);
    expect(text, containsAll(groupingText));
    expect(
      text,
      containsAll([
        '7,500.00',
        'Scaling and polishing\nTeeth cleaning',
        '₹18,300.00',
      ]),
    );
  });

  test('an estimate issued before the plan hash was recorded prints its own '
      'lines', () {
    final unbound = Estimate.fromJson({
      ...sampleEstimate().toJson(),
      'planSnapshotHash': null,
    });
    final builder = pdf(unbound);
    expect(builder.groupedByPlan, isFalse);
    expect(lineCells(builder).skip(7), ownLineCells);
  });

  test('the same lines under another plan or plan version are not the lines '
      'it was issued from', () {
    for (final other in [
      TreatmentPlan.fromJson({...samplePlan.toJson(), 'id': 'plan-2'}),
      TreatmentPlan.fromJson({...samplePlan.toJson(), 'version': 2}),
    ]) {
      final builder = pdf(sampleEstimate(), plan: other);
      expect(builder.groupedByPlan, isFalse);
      expect(lineCells(builder).skip(7), ownLineCells);
    }
  });

  test('a taxable alternative added since puts no GST and no GSTIN on an '
      'estimate issued without it', () {
    final builder = pdf(
      sampleEstimate(),
      lines: [...samplePlanLines, veneerSince],
    );
    expect(clinic.isGstRegistered, isTrue);
    expect(builder.alternativesShowGst, isFalse);
    expect(builder.supplierGstin, isNull);
    expect(headerText(builder), everyElement(isNot(contains('GSTIN'))));
    expect(
      bodyText(builder),
      everyElement(
        isNot(anyOf(contains('GST'), contains('Taxable'), contains('Veneer'))),
      ),
    );
  });
}

/// A line added to the plan after the estimate: scaling in the first phase.
final TreatmentPlanLine plannedScaling = planLine(
  id: 'pl6',
  code: 'SCALING',
  name: 'Scaling and polishing',
  layman: 'Teeth cleaning',
  fee: const Money.rupees(1800),
  sequence: 1,
);

/// An alternative added to the plan after the estimate.
final TreatmentPlanLine bridgeAlternative = planLine(
  id: 'pl7',
  code: 'BRG-PFM',
  name: 'PFM bridge',
  layman: 'Fixed bridge',
  fee: const Money.rupees(18000),
  tooth: t('46'),
  phase: 1,
  alternative: true,
  group: 'Instead of the crown',
);

/// A cosmetic (taxable) alternative added to the plan after the estimate.
final TreatmentPlanLine veneerSince = planLine(
  id: 'pl8',
  code: 'SMILE-VNR',
  name: 'Porcelain veneer',
  layman: 'Veneer',
  fee: const Money.rupees(15000),
  tooth: t('11'),
  phase: 1,
  alternative: true,
  group: 'Instead of the crown',
  gstClass: GstClass.cosmeticTaxable,
);
