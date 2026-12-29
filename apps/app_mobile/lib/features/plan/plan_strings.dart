/// Copy of the plan flow, kept in one table for the translation hook.
library;

/// Plan-flow copy (English; translation hook via `AppStrings` later).
abstract final class PlanStrings {
  /// Issues the first estimate of a plan and opens it.
  static const String createEstimate = 'Create estimate';

  /// Issues estimate [version] and opens it.
  static String createEstimateVersion(int version) =>
      'Create estimate v$version';

  /// The patient accepts the plan and signs.
  static const String acceptAndSign = 'Accept and sign';

  /// Acceptance (and treatment) needs a written estimate first.
  static const String estimateRequired =
      'Issue a written estimate before accepting the plan, or record that '
      'the patient declined one';

  /// The lines changed after the latest estimate was issued.
  static const String planChangedSinceEstimate =
      'Plan changed since the last estimate. Issue a new estimate before '
      'accepting.';

  /// Refusal shown when another phone's estimate arrives during signing.
  static const String estimateArrivedWhileSigning =
      'A newer estimate arrived while the patient was signing. Show it to '
      'them, then accept again.';

  /// Accepted lines no longer match the frozen snapshot.
  static const String snapshotMismatch =
      'Plan lines differ from the snapshot frozen at acceptance';

  /// Totals card subtitle for a clinic that charges GST.
  static const String preTaxEstimate =
      'Pre-tax patient estimate. GST, where a line is taxable, is shown per '
      'line and on the estimate.';

  /// Totals card subtitle for a clinic without a GSTIN.
  static const String estimateWithoutGst =
      'Patient estimate. The clinic is not GST registered, so no GST is '
      'added.';

  /// Acceptance (and treatment) needs a new estimate: GST rose since the
  /// latest one.
  static const String gstRoseSinceEstimate =
      'GST on this plan went up since the last estimate. Issue a new '
      'estimate before accepting the plan or starting treatment.';

  /// Plan builder banner when GST rose since estimate [version] by [rise].
  static String gstRoseSince(int version, String rise) =>
      'GST went up by $rise since estimate v$version. Issue a new estimate '
      'before accepting or starting treatment.';

  /// Suggested revision reason once the clinic has registered for GST.
  static const String gstRegisteredReason =
      'The clinic is now registered for GST, so GST is added to the taxable '
      'treatment.';

  /// Suggested revision reason when a GST rate rose.
  static const String gstRateRoseReason =
      'The GST rate on part of the treatment went up.';

  /// A line's class when the clinic charges it no GST.
  static String noGst(String classLabel) => '$classLabel, no GST';
}
