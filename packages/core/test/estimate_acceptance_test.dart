import 'package:ampdent_core/ampdent_core.dart';
import 'package:test/test.dart';

final _issued1 = DateTime.utc(2026, 10, 18, 9);
final _issued2 = DateTime.utc(2026, 10, 18, 9, 20);
final _signed = DateTime.utc(2026, 10, 18, 9, 30);
final _later = DateTime.utc(2026, 10, 20, 11);

/// A plan, accepted at [acceptedAt] on lines hashing to [snapshotHash].
TreatmentPlan _plan({
  String id = 'plan-1',
  DateTime? acceptedAt,
  String? snapshotHash = 'hash-b',
  String? declined,
  String? signedId,
}) => TreatmentPlan(
  id: id,
  clinicId: 'clinic-1',
  patientId: 'patient-1',
  title: 'Lower left molar',
  status: acceptedAt == null
      ? TreatmentPlanStatus.active
      : TreatmentPlanStatus.accepted,
  acceptedAt: acceptedAt,
  acceptedBySignerName: acceptedAt == null ? null : 'Asha Rao (Self)',
  acceptedSignatureHash: acceptedAt == null ? null : 'sig',
  snapshotHash: acceptedAt == null ? null : snapshotHash,
  acceptedEstimateId: signedId,
  estimateDeclinedReason: declined,
  createdBy: 'member-1',
  createdAt: _issued1,
  updatedAt: acceptedAt ?? _issued1,
);

Estimate _estimate(
  int version, {
  required DateTime issuedAt,
  EstimateStatus status = EstimateStatus.issued,
  String planId = 'plan-1',
  String? hash = 'hash-b',
  String? id,
}) => Estimate(
  id: id ?? 'est-$version',
  clinicId: 'clinic-1',
  patientId: 'patient-1',
  planId: planId,
  version: version,
  number: 'DRAFT-EST-202610-000$version',
  subtotal: const Money.rupees(5000),
  discountTotal: const Money.zero(),
  taxTotal: const Money.zero(),
  grandTotal: const Money.rupees(5000),
  issuedAt: issuedAt,
  issuedBy: 'member-1',
  justification: version > 1 ? 'Revised' : null,
  status: status,
  planSnapshotHash: hash,
  createdAt: issuedAt,
);

void main() {
  group('acceptedEstimateOf', () {
    test('none while the plan is not accepted', () {
      expect(
        acceptedEstimateOf(_plan(), [_estimate(1, issuedAt: _issued1)]),
        isNull,
      );
    });

    test('the only estimate, issued before the signature', () {
      final only = _estimate(1, issuedAt: _issued1);
      expect(acceptedEstimateOf(_plan(acceptedAt: _signed), [only]), only);
    });

    test('the latest version at the signature, not the one it replaced', () {
      final v1 = _estimate(
        1,
        issuedAt: _issued1,
        status: EstimateStatus.superseded,
        hash: 'hash-a',
      );
      final v2 = _estimate(2, issuedAt: _issued2);
      final plan = _plan(acceptedAt: _signed);
      expect(acceptedEstimateOf(plan, [v1, v2]), v2);
      expect(acceptedEstimateOf(plan, [v2, v1]), v2);
    });

    test('also when the replaced version came from the same plan lines', () {
      // Re-issued with nothing in the plan changed (a longer validity, a
      // GST rise): both versions hash alike, the later one was signed.
      final v1 = _estimate(
        1,
        issuedAt: _issued1,
        status: EstimateStatus.superseded,
      );
      final v2 = _estimate(2, issuedAt: _issued2);
      expect(acceptedEstimateOf(_plan(acceptedAt: _signed), [v1, v2]), v2);
    });

    test('a version issued after the signature is not it: the one signed '
        'stays the accepted one although it is now superseded', () {
      final v1 = _estimate(
        1,
        issuedAt: _issued1,
        status: EstimateStatus.superseded,
      );
      final v2 = _estimate(2, issuedAt: _later);
      expect(acceptedEstimateOf(_plan(acceptedAt: _signed), [v1, v2]), v1);
    });

    test('an estimate issued at the very moment of the signature counts', () {
      final only = _estimate(1, issuedAt: _signed);
      expect(acceptedEstimateOf(_plan(acceptedAt: _signed), [only]), only);
    });

    test('none when the plan was accepted with no estimate, also once one '
        'is issued afterwards', () {
      final plan = _plan(
        acceptedAt: _signed,
        declined: 'Patient did not want a written estimate',
      );
      expect(acceptedEstimateOf(plan, const []), isNull);
      expect(
        acceptedEstimateOf(plan, [_estimate(1, issuedAt: _later)]),
        isNull,
      );
    });

    test('drafts and other plans\' estimates never count', () {
      final plan = _plan(acceptedAt: _signed);
      expect(
        acceptedEstimateOf(plan, [
          _estimate(3, issuedAt: _issued2, status: EstimateStatus.draft),
          _estimate(2, issuedAt: _issued2, planId: 'plan-2'),
        ]),
        isNull,
      );
      final v1 = _estimate(1, issuedAt: _issued1);
      expect(
        acceptedEstimateOf(plan, [
          v1,
          _estimate(3, issuedAt: _issued2, status: EstimateStatus.draft),
          _estimate(2, issuedAt: _issued2, planId: 'plan-2'),
        ]),
        v1,
      );
    });

    test('none when the latest version at the signature is bound to other '
        'plan lines than the ones signed for', () {
      // The version the plan was signed on never reached this phone, or its
      // clock ran ahead: the older one must not take its place.
      final v1 = _estimate(
        1,
        issuedAt: _issued1,
        status: EstimateStatus.superseded,
        hash: 'hash-a',
      );
      expect(acceptedEstimateOf(_plan(acceptedAt: _signed), [v1]), isNull);
    });

    test('an estimate or a plan without a hash is told by time alone', () {
      final unbound = _estimate(1, issuedAt: _issued1, hash: null);
      expect(
        acceptedEstimateOf(_plan(acceptedAt: _signed), [unbound]),
        unbound,
      );
      final bound = _estimate(1, issuedAt: _issued1, hash: 'hash-a');
      expect(
        acceptedEstimateOf(_plan(acceptedAt: _signed, snapshotHash: null), [
          bound,
        ]),
        bound,
      );
    });
  });

  group('acceptedEstimateOf, recorded at acceptance', () {
    test('is that estimate, whatever other phones issued and their clocks '
        'say', () {
      final v1 = _estimate(1, issuedAt: _issued1);
      // Issued by a phone whose clock runs ahead, and the one signed.
      final v2 = _estimate(2, issuedAt: _later);
      // Issued offline on another phone from the same lines.
      final v3 = _estimate(3, issuedAt: _issued2);
      final plan = _plan(acceptedAt: _signed, signedId: 'est-2');
      expect(acceptedEstimateOf(plan, [v1, v2, v3]), v2);
      final read = TreatmentPlan.fromJson(plan.toJson());
      expect(read.acceptedEstimateId, 'est-2');
      // Without the record, the times name the wrong one.
      expect(acceptedEstimateOf(_plan(acceptedAt: _signed), [v1, v2, v3]), v3);
    });

    test('none while that estimate has not reached this phone', () {
      final plan = _plan(acceptedAt: _signed, signedId: 'est-2');
      expect(
        acceptedEstimateOf(plan, [_estimate(1, issuedAt: _issued1)]),
        isNull,
      );
    });

    test('none on a plan not accepted, or accepted without a written '
        'estimate, whatever estimate it still names', () {
      final v1 = _estimate(1, issuedAt: _issued1);
      expect(acceptedEstimateOf(_plan(signedId: 'est-1'), [v1]), isNull);
      final declined = _plan(
        acceptedAt: _signed,
        signedId: 'est-1',
        declined: 'Did not want one',
      );
      expect(acceptedEstimateOf(declined, [v1]), isNull);
    });
  });

  test('latestEstimate is the same on every phone when two issued one '
      'version while offline', () {
    final a = _estimate(2, issuedAt: _issued1, id: 'est-a');
    final b = _estimate(2, issuedAt: _issued1, id: 'est-b');
    final later = _estimate(2, issuedAt: _issued2, id: 'est-0');
    expect(latestEstimate([a, b]), b);
    expect(latestEstimate([b, a]), b);
    expect(latestEstimate([later, a, b]), later);
    expect(latestEstimate([a, b, later]), later);
    expect(
      latestEstimate([
        a,
        _estimate(3, issuedAt: _issued2, status: EstimateStatus.draft),
      ]),
      a,
    );
  });
}
