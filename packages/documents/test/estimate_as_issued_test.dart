import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_documents/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'fixtures_clinical.dart';
import 'fixtures_estimate.dart';

/// Estimates issued before the plan was stored on them
/// (`Estimate.planSnapshot`, schema v7; `estimate_stored_plan_test.dart`
/// covers those that have it): they print grouped only while the plan still
/// holds the lines they were issued from.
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

  group('after the plan changes, an estimate that stores no plan prints its '
      'own lines', () {
    for (final MapEntry(key: what, value: lines) in planChanges.entries) {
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
