import 'package:ampdent_core/ampdent_core.dart';

import 'actor_context.dart';

/// Treatment plans with lines, acceptance snapshots and versioned estimates.
abstract class TreatmentPlanRepository {
  /// Plan by id.
  Future<TreatmentPlan?> getPlan(String planId);

  /// Live lines of a plan ordered by phase then sequence.
  Future<List<TreatmentPlanLine>> linesForPlan(String planId);

  /// Stream of a patient's plans, newest first.
  Stream<List<TreatmentPlan>> watchPlans(String patientId);

  /// Stream of a plan's live lines.
  Stream<List<TreatmentPlanLine>> watchLines(String planId);

  /// The patient's active plan, if any.
  Future<TreatmentPlan?> activePlan(String patientId);

  /// Saves the plan and its full line set. Lines missing from [lines] are
  /// marked removed (never deleted). Throws [StateError] when the plan has
  /// been accepted (lines are frozen); revise it instead.
  Future<TreatmentPlan> savePlan(
    ActorContext ctx,
    TreatmentPlan plan,
    List<TreatmentPlanLine> lines,
  );

  /// Makes [planId] the active plan and moves other active plans of the
  /// patient to `inactive`.
  Future<TreatmentPlan> activatePlan(ActorContext ctx, String planId);

  /// Changes a plan's status.
  Future<TreatmentPlan> setPlanStatus(
    ActorContext ctx,
    String planId,
    TreatmentPlanStatus status,
  );

  /// Records acceptance: computes and stores the snapshot hash over the live
  /// lines, stamps the signer and moves the plan to `accepted`. Records the
  /// plan's latest estimate as the one signed, unless the patient declined a
  /// written one ([estimateDeclinedReason]).
  Future<TreatmentPlan> acceptPlan(
    ActorContext ctx,
    String planId, {
    required String signerName,
    String? signatureHash,
    String? estimateDeclinedReason,
    DateTime? at,
  });

  /// Creates version n+1 of a plan (copying live lines with new ids) and
  /// marks the old plan `superseded`.
  Future<TreatmentPlan> revisePlan(
    ActorContext ctx,
    String planId, {
    String? title,
  });

  /// Estimates for a plan, oldest version first.
  Future<List<Estimate>> estimatesForPlan(String planId);

  /// Estimates for a patient, newest first.
  Future<List<Estimate>> estimatesForPatient(String patientId);

  /// Estimate by id.
  Future<Estimate?> getEstimate(String id);

  /// Stores an estimate as given: its lines, rates and totals are the
  /// caller's (only [estimateFromPlan] applies the clinic's GST rule).
  /// Throws [ArgumentError] when `version > 1` and no justification is
  /// given; earlier issued versions for the same plan move to `superseded`.
  ///
  /// The number is minted here, on the phone, and is final once the
  /// estimate is issued: an estimate stored as issued (any status but
  /// `draft`) with an empty or `DRAFT-` number gets `EST-00001` on the
  /// clinic's primary device and `EST-<code>-00001` on any other, and keeps
  /// it for good. An estimate stored as a draft with an empty number gets a
  /// `DRAFT-EST-yyyyMM-<code>-0001` one until it is issued. An estimate
  /// issued earlier keeps the number it has.
  Future<Estimate> issueEstimate(ActorContext ctx, Estimate estimate);

  /// Builds and stores the next estimate version from a plan's live lines,
  /// each line at `gstPercentCharged`: the clinic's GST rate table (or
  /// [rates]) when it is GST registered, 0 when it is not. The estimate
  /// keeps the plan as it is at this moment (`Estimate.planSnapshot`), so
  /// it reprints with its phases and alternatives after the plan changes.
  /// Throws [StateError] when the clinic row is missing.
  Future<Estimate> estimateFromPlan(
    ActorContext ctx,
    String planId, {
    GstRateTable? rates,
    String? justification,
    DateTime? validUntil,
    DateTime? at,
  });

  /// Changes an estimate's status. A draft that leaves `draft` is issued
  /// here and gets its final number, as in [issueEstimate].
  Future<Estimate> setEstimateStatus(
    ActorContext ctx,
    String id,
    EstimateStatus status,
  );
}
