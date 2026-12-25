import 'estimate.dart';
import 'treatment_plan.dart';

/// The estimate the patient accepted with [plan], among [estimates] (every
/// estimate issued for the plan): the latest version that had been issued
/// when the plan was signed, or null.
///
/// Acceptance is recorded on the plan alone (`TreatmentPlan.acceptedAt`,
/// the signer and the signature hash), and a plan is only accepted on its
/// latest estimate, so the accepted version is told by time:
///
/// * a version another one replaced before the signature is not it;
/// * a version issued after the signature is not it either (a re-issue for
///   a GST rise before the first sitting): the patient signed the one
///   before, which stays the accepted one although it is now superseded.
///
/// Null when the plan is not accepted, when it was accepted with no
/// estimate (the patient declined a written one), and when the latest
/// version at the signature is bound to other plan lines than the ones
/// signed for (its `planSnapshotHash` against the plan's `snapshotHash`):
/// then no estimate of the plan is the accepted one.
Estimate? acceptedEstimateOf(TreatmentPlan plan, Iterable<Estimate> estimates) {
  final acceptedAt = plan.acceptedAt;
  if (acceptedAt == null) return null;
  Estimate? latest;
  for (final e in estimates) {
    if (e.planId != plan.id || e.status == EstimateStatus.draft) continue;
    if (e.issuedAt.isAfter(acceptedAt)) continue;
    if (latest == null || e.version > latest.version) latest = e;
  }
  final issuedHash = latest?.planSnapshotHash;
  final signedHash = plan.snapshotHash;
  if (issuedHash != null && signedHash != null && issuedHash != signedHash) {
    return null;
  }
  return latest;
}
