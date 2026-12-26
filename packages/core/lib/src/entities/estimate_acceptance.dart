import 'estimate.dart';
import 'treatment_plan.dart';

/// The latest of a plan's [estimates], drafts aside: the highest version.
/// Two phones can issue the same version while offline; the later issued
/// wins, then the higher id, so every phone picks the same one.
Estimate? latestEstimate(Iterable<Estimate> estimates) {
  Estimate? latest;
  for (final e in estimates) {
    if (e.status == EstimateStatus.draft) continue;
    if (latest == null || _compareIssue(e, latest) > 0) latest = e;
  }
  return latest;
}

int _compareIssue(Estimate a, Estimate b) {
  final version = a.version.compareTo(b.version);
  if (version != 0) return version;
  final issued = a.issuedAt.compareTo(b.issuedAt);
  return issued != 0 ? issued : a.id.compareTo(b.id);
}

/// The estimate the patient accepted with [plan], among [estimates] (every
/// estimate issued for the plan), or null. A version another one replaced
/// before the signature is not it, nor is one issued after the signature.
///
/// Acceptance records it (`TreatmentPlan.acceptedEstimateId`); null when
/// that estimate is not among [estimates] (not synced to this phone yet).
///
/// A plan with none recorded, as when a build before schema v9 accepted it,
/// has only the time it was signed, so its estimate is worked out: the latest
/// version that had been issued by then, because a plan is only accepted on
/// its latest estimate. That can be wrong when another phone had issued a
/// version the signing phone did not have, or the phones' clocks disagreed.
///
/// Null when the plan is not accepted, when it was accepted with no
/// estimate (the patient declined a written one), and when the version
/// worked out is bound to other plan lines than the ones signed for (its
/// `planSnapshotHash` against the plan's `snapshotHash`): then no estimate
/// of the plan is the accepted one.
Estimate? acceptedEstimateOf(TreatmentPlan plan, Iterable<Estimate> estimates) {
  final acceptedAt = plan.acceptedAt;
  if (acceptedAt == null || plan.estimateDeclinedReason != null) return null;
  final recorded = plan.acceptedEstimateId;
  if (recorded != null) {
    return estimates.where((e) => e.id == recorded).firstOrNull;
  }
  final latest = latestEstimate(
    estimates.where(
      (e) => e.planId == plan.id && !e.issuedAt.isAfter(acceptedAt),
    ),
  );
  final issuedHash = latest?.planSnapshotHash;
  final signedHash = plan.snapshotHash;
  if (issuedHash != null && signedHash != null && issuedHash != signedHash) {
    return null;
  }
  return latest;
}
