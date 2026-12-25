import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:test/test.dart';

final _t0 = DateTime.utc(2026, 10, 18, 9, 30);

TreatmentPlan _plan() => TreatmentPlan(
  id: 'plan-1',
  clinicId: 'clinic-1',
  patientId: 'patient-1',
  title: 'Lower left molar',
  phases: const [
    PlanPhase(index: 0, name: 'Pain relief', note: 'urgent'),
    PlanPhase(index: 1, name: 'Restoration'),
  ],
  createdBy: 'member-1',
  createdAt: _t0,
  updatedAt: _t0,
);

TreatmentPlanLine _line(
  String id,
  String code,
  Money fee, {
  int phase = 0,
  bool alternative = false,
}) => TreatmentPlanLine(
  id: id,
  planId: 'plan-1',
  clinicId: 'clinic-1',
  patientId: 'patient-1',
  catalogItemId: 'cat-$code',
  code: code,
  name: code,
  laymanName: code,
  tooth: ToothId.parse('36'),
  teeth: [ToothId.parse('36')],
  surfaces: const SurfaceSet.empty(),
  treatmentArea: TreatmentArea.tooth,
  phaseIndex: phase,
  unitFee: fee,
  isAlternative: alternative,
  alternativeGroup: alternative ? 'Crown material' : null,
);

List<TreatmentPlanLine> _lines() => [
  _line('l-1', 'RCT-MOL', const Money.rupees(5000)),
  _line('l-2', 'CRN-ZIR', const Money.rupees(10000), phase: 1),
  _line(
    'l-3',
    'CRN-PFM',
    const Money.rupees(5000),
    phase: 1,
    alternative: true,
  ),
];

Estimate _estimate({EstimatePlanSnapshot? planSnapshot}) => Estimate(
  id: 'est-1',
  clinicId: 'clinic-1',
  patientId: 'patient-1',
  planId: 'plan-1',
  version: 1,
  number: 'DRAFT-EST-202610-0001',
  lines: [
    EstimateLine(
      description: 'RCT-MOL',
      tooth: ToothId.parse('36'),
      unitFee: const Money.rupees(5000),
      gstClass: GstClass.exemptHealthcare,
      lineTotal: const Money.rupees(5000),
    ),
  ],
  subtotal: const Money.rupees(5000),
  discountTotal: const Money.zero(),
  taxTotal: const Money.zero(),
  grandTotal: const Money.rupees(5000),
  issuedAt: _t0,
  issuedBy: 'member-1',
  status: EstimateStatus.issued,
  planVersion: 1,
  planSnapshotHash: computePlanSnapshotHash(_plan(), _lines()),
  planSnapshot: planSnapshot,
  createdAt: _t0,
);

void main() {
  group('EstimatePlanSnapshot', () {
    test('freezes the title, the phases and every line of the plan', () {
      final frozen = EstimatePlanSnapshot.of(
        _plan(),
        _lines(),
        clinicGstRegistered: true,
      );
      expect(frozen.planTitle, 'Lower left molar');
      expect(frozen.phases.map((p) => p.name), ['Pain relief', 'Restoration']);
      expect(frozen.lines.map((l) => l.id), ['l-1', 'l-2', 'l-3']);
      expect(frozen.lines.last.isAlternative, isTrue);
      expect(frozen.clinicGstRegistered, isTrue);
      // The lines it holds are the ones an estimate's hash is made from.
      expect(
        computePlanSnapshotHash(_plan(), frozen.lines),
        computePlanSnapshotHash(_plan(), _lines()),
      );
    });

    test('is a copy: later changes to the lists it was made from do not '
        'reach it, and its own lists cannot be changed', () {
      final lines = _lines();
      final frozen = EstimatePlanSnapshot.of(
        _plan(),
        lines,
        clinicGstRegistered: false,
      );
      lines
        ..removeLast()
        ..add(_line('l-9', 'SCALING', const Money.rupees(1200)));
      expect(frozen.lines.map((l) => l.id), ['l-1', 'l-2', 'l-3']);
      expect(() => frozen.lines.add(lines.last), throwsUnsupportedError);
      expect(
        () => frozen.phases.add(const PlanPhase(index: 2, name: 'Review')),
        throwsUnsupportedError,
      );
    });

    test('round-trips through JSON text', () {
      final frozen = EstimatePlanSnapshot.of(
        _plan(),
        _lines(),
        clinicGstRegistered: true,
      );
      final decoded = EstimatePlanSnapshot.fromJson(
        (jsonDecode(jsonEncode(frozen.toJson())) as Map)
            .cast<String, Object?>(),
      );
      expect(decoded.toJson(), equals(frozen.toJson()));
      expect(decoded.phases.first.note, 'urgent');
      expect(decoded.lines.last.alternativeGroup, 'Crown material');
      expect(decoded.clinicGstRegistered, isTrue);
    });

    test('reads a snapshot that carries only a title', () {
      final decoded = EstimatePlanSnapshot.fromJson(const {
        'planTitle': 'Lower left molar',
      });
      expect(decoded.planTitle, 'Lower left molar');
      expect(decoded.phases, isEmpty);
      expect(decoded.lines, isEmpty);
      expect(decoded.clinicGstRegistered, isFalse);
    });
  });

  group('Estimate.planSnapshot', () {
    test('round-trips with the estimate', () {
      final issued = _estimate(
        planSnapshot: EstimatePlanSnapshot.of(
          _plan(),
          _lines(),
          clinicGstRegistered: true,
        ),
      );
      final decoded = Estimate.fromJson(
        (jsonDecode(jsonEncode(issued.toJson())) as Map)
            .cast<String, Object?>(),
      );
      expect(decoded.toJson(), equals(issued.toJson()));
      expect(decoded.planSnapshot!.lines, hasLength(3));
    });

    test('an estimate without one has the JSON it always had, so the hash '
        'printed on it does not move', () {
      final old = _estimate();
      expect(old.toJson().containsKey('planSnapshot'), isFalse);
      expect(Estimate.fromJson(old.toJson()).planSnapshot, isNull);
      // The same estimate with a frozen plan hashes differently: the plan
      // is part of the document.
      final withPlan = _estimate(
        planSnapshot: EstimatePlanSnapshot.of(
          _plan(),
          _lines(),
          clinicGstRegistered: true,
        ),
      );
      expect(jsonEncode(withPlan.toJson()), isNot(jsonEncode(old.toJson())));
    });

    test('survives a status change', () {
      final issued = _estimate(
        planSnapshot: EstimatePlanSnapshot.of(
          _plan(),
          _lines(),
          clinicGstRegistered: true,
        ),
      );
      final superseded = issued.copyWith(status: EstimateStatus.superseded);
      expect(
        superseded.planSnapshot!.toJson(),
        equals(issued.planSnapshot!.toJson()),
      );
    });
  });
}
