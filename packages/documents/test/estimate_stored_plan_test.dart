import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_documents/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'fixtures_clinical.dart';
import 'fixtures_estimate.dart';

/// [sampleEstimate] as an estimate issued today is stored: with the plan it
/// was issued from ([lines] of [plan]) frozen on it.
Estimate storedEstimate({
  TreatmentPlan? plan,
  List<TreatmentPlanLine>? lines,
  bool gstRegistered = true,
}) => sampleEstimate().copyWith(
  planSnapshotHash: computePlanSnapshotHash(
    plan ?? samplePlan,
    lines ?? samplePlanLines,
  ),
  planSnapshot: EstimatePlanSnapshot.of(
    plan ?? samplePlan,
    lines ?? samplePlanLines,
    clinicGstRegistered: gstRegistered,
  ),
);

/// [samplePlan] renamed, with its phases renamed and re-noted.
final TreatmentPlan renamedPlan = samplePlan.copyWith(
  title: 'Renamed since',
  phases: const [
    PlanPhase(index: 0, name: 'Emergency', note: 'Same day'),
    PlanPhase(index: 1, name: 'Crown'),
  ],
);

void main() {
  /// Opens [estimate] with the plan as it is now ([plan] with [lines]);
  /// with [noPlan], with no plan at hand at all.
  EstimatePdf pdf(
    Estimate estimate, {
    TreatmentPlan? plan,
    List<TreatmentPlanLine>? lines,
    bool noPlan = false,
    Clinic? on,
  }) => EstimatePdf(
    clinic: on ?? clinic,
    dentist: dentist,
    patient: patient,
    estimate: estimate,
    plan: noPlan ? null : plan ?? samplePlan,
    planLines: noPlan ? const [] : lines ?? samplePlanLines,
    theme: testTheme(),
  );

  test('an estimate that stores its plan prints as it did before plans were '
      'stored: grouped by phase, with the alternatives', () {
    final stored = pdf(storedEstimate());
    expect(stored.groupedByPlan, isTrue);
    expect(stored.printedPlan, same(stored.estimate.planSnapshot));
    final text = bodyText(stored);
    expect(text, containsAll(groupingText));
    expect(text, contains('After 2 weeks review'));
    expect(text, contains('PFM crown\nTooth cap (metal-ceramic)'));
    expect(text, contains('Phase subtotal: ₹9,000.00'));
    // The same pages as the estimate without a stored plan, opened on the
    // plan it was issued from.
    final before = pdf(sampleEstimate());
    expect(text, bodyText(before));
    expect(headerText(stored), headerText(before));
  });

  group('whatever the plan is now, it prints the plan it was issued from', () {
    final asIssued = bodyText(pdf(storedEstimate()));
    final hashAsIssued = pdf(storedEstimate()).documentHash;

    void printsAsIssued(EstimatePdf builder) {
      expect(builder.groupedByPlan, isTrue);
      expect(bodyText(builder), asIssued);
      expect(builder.documentHash, hashAsIssued);
    }

    for (final MapEntry(key: what, value: lines) in planChanges.entries) {
      test('after a change to $what', () async {
        final builder = pdf(storedEstimate(), lines: lines);
        printsAsIssued(builder);
        expect((await builder.build()).take(4), '%PDF'.codeUnits);
      });
    }

    test('after the plan and its phases are renamed', () {
      final builder = pdf(storedEstimate(), plan: renamedPlan);
      printsAsIssued(builder);
      final text = bodyText(builder);
      expect(
        text,
        containsAll([
          'Lower right restoration',
          'Phase 1: Pain relief and endodontics',
          'Phase 2: Restoration',
          'After 2 weeks review',
        ]),
      );
      expect(
        text,
        everyElement(
          isNot(
            anyOf(
              contains('Renamed since'),
              contains('Emergency'),
              contains('Same day'),
              contains('Phase 2: Crown'),
            ),
          ),
        ),
      );
    });

    test('after every line of the plan is gone', () {
      printsAsIssued(pdf(storedEstimate(), lines: const []));
    });

    test('with no plan at hand', () {
      printsAsIssued(pdf(storedEstimate(), noPlan: true));
    });

    test('under another plan or plan version', () {
      for (final other in [
        TreatmentPlan.fromJson({...samplePlan.toJson(), 'id': 'plan-2'}),
        TreatmentPlan.fromJson({...samplePlan.toJson(), 'version': 2}),
      ]) {
        printsAsIssued(pdf(storedEstimate(), plan: other));
      }
    });

    test('after it is read back from its JSON', () {
      final reread = Estimate.fromJson(storedEstimate().toJson());
      printsAsIssued(pdf(reread, lines: planChanges['a fee']));
    });
  });

  test('version 1 and version 2 each print their own plan, whichever the '
      'plan holds now', () {
    final planNow = [
      ...withLine('pl1', (l) => l.copyWith(unitFee: const Money.rupees(7500))),
      plannedScaling,
    ];
    final v1 = storedEstimate().copyWith(status: EstimateStatus.superseded);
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
      planVersion: renamedPlan.version,
      planSnapshotHash: computePlanSnapshotHash(renamedPlan, planNow),
      planSnapshot: EstimatePlanSnapshot.of(
        renamedPlan,
        planNow,
        clinicGstRegistered: true,
      ),
      createdAt: now,
    );

    for (final lines in [planNow, samplePlanLines]) {
      final old = pdf(v1, plan: renamedPlan, lines: lines);
      expect(old.groupedByPlan, isTrue);
      expect(old.watermark, 'SUPERSEDED');
      final oldText = bodyText(old);
      expect(oldText, containsAll(groupingText));
      expect(
        oldText,
        containsAll([
          'Lower right restoration',
          '6,000.00',
          'Phase subtotal: ₹9,000.00',
          '₹15,000.00',
        ]),
      );
      expect(
        oldText,
        everyElement(
          isNot(
            anyOf(
              contains('7,500'),
              contains('Scaling'),
              contains('18,300'),
              contains('Renamed since'),
              contains('Emergency'),
            ),
          ),
        ),
      );

      final latest = pdf(v2, plan: renamedPlan, lines: lines);
      expect(latest.groupedByPlan, isTrue);
      expect(
        bodyText(latest),
        containsAll([
          'Renamed since',
          'Phase 1: Emergency',
          'Same day',
          'Phase 2: Crown',
          'Alternative options',
          '7,500.00',
          'Scaling and polishing\nTeeth cleaning',
          '₹18,300.00',
        ]),
      );
    }
  });

  group('GST on the alternatives follows the clinic at issue', () {
    final withVeneer = [...samplePlanLines, veneerSince];

    test('issued with a GSTIN: a taxable alternative is marked, and stays '
        'marked', () {
      final builder = pdf(storedEstimate(lines: withVeneer));
      expect(builder.showsGst, isFalse);
      expect(builder.alternativesShowGst, isTrue);
      expect(builder.supplierGstin, clinic.gstin);
      expect(headerText(builder), contains(contains('GSTIN')));
      expect(bodyText(builder), containsAll(['GST', 'Taxable', 'Exempt']));
    });

    test('issued without a GSTIN: nothing about GST is printed, also after '
        'the clinic registers', () {
      final issued = storedEstimate(lines: withVeneer, gstRegistered: false);
      for (final today in [unregisteredClinic, clinic]) {
        final builder = pdf(issued, lines: withVeneer, on: today);
        expect(builder.groupedByPlan, isTrue);
        expect(builder.alternativesShowGst, isFalse);
        expect(builder.supplierGstin, isNull);
        expect(headerText(builder), everyElement(isNot(contains('GSTIN'))));
        final text = bodyText(builder);
        expect(text, contains('Porcelain veneer\nVeneer'));
        expect(
          text,
          everyElement(isNot(anyOf(contains('GST'), contains('Taxable')))),
        );
      }
      // Without the stored plan the same lines would follow today's
      // registration, which is all such an estimate has to go by.
      final unstored = pdf(
        sampleEstimate().copyWith(
          planSnapshotHash: computePlanSnapshotHash(samplePlan, withVeneer),
        ),
        lines: withVeneer,
      );
      expect(unstored.alternativesShowGst, isTrue);
    });
  });

  test('a stored plan with no lines lists the estimate\'s own lines under '
      'the title at issue', () {
    final builder = pdf(
      sampleEstimate().copyWith(
        planSnapshot: const EstimatePlanSnapshot(
          planTitle: 'Lower right restoration',
        ),
      ),
      plan: renamedPlan,
      lines: planChanges['a line added'],
    );
    expect(builder.groupedByPlan, isFalse);
    expect(lineCells(builder).skip(7), ownLineCells);
    final text = bodyText(builder);
    expect(text, contains('Lower right restoration'));
    expect(
      text,
      everyElement(isNot(anyOf(contains('Renamed'), contains('Scaling')))),
    );
  });
}
