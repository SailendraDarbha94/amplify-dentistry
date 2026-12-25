import 'package:meta/meta.dart';

import 'treatment_plan.dart';
import 'treatment_plan_line.dart';

/// The plan as it was when an estimate was issued: everything the printed
/// estimate shows beyond its own priced lines (the plan title, the phases,
/// each line's code, names, teeth and phase, and the alternatives offered).
/// Frozen on the estimate, so a reprint never depends on the plan, which
/// goes on changing: an estimate is the document the patient was given.
@immutable
class EstimatePlanSnapshot {
  /// Creates a snapshot.
  const EstimatePlanSnapshot({
    required this.planTitle,
    this.phases = const [],
    this.lines = const [],
    this.clinicGstRegistered = false,
  });

  /// [plan] with its live [lines], as an estimate issued now freezes them.
  factory EstimatePlanSnapshot.of(
    TreatmentPlan plan,
    Iterable<TreatmentPlanLine> lines, {
    required bool clinicGstRegistered,
  }) => EstimatePlanSnapshot(
    planTitle: plan.title,
    phases: List.unmodifiable(plan.phases),
    lines: List.unmodifiable(lines),
    clinicGstRegistered: clinicGstRegistered,
  );

  /// Title of the plan at issue.
  final String planTitle;

  /// Phases of the plan at issue.
  final List<PlanPhase> phases;

  /// Every live line of the plan at issue, alternatives included: the lines
  /// the estimate's `planSnapshotHash` was computed from.
  final List<TreatmentPlanLine> lines;

  /// Whether the clinic had a GSTIN at issue. An alternative is not priced
  /// on the estimate, so whether its GST class is marked follows this
  /// (a clinic without a GSTIN charges no GST, CGST Act s.32(1)).
  final bool clinicGstRegistered;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'planTitle': planTitle,
    'phases': phases.map((p) => p.toJson()).toList(),
    'lines': lines.map((l) => l.toJson()).toList(),
    'clinicGstRegistered': clinicGstRegistered,
  };

  /// Parses the JSON form.
  factory EstimatePlanSnapshot.fromJson(Map<String, Object?> json) =>
      EstimatePlanSnapshot(
        planTitle: json['planTitle'] as String,
        phases: [
          for (final p in json['phases'] as List? ?? const [])
            PlanPhase.fromJson((p as Map).cast<String, Object?>()),
        ],
        lines: [
          for (final l in json['lines'] as List? ?? const [])
            TreatmentPlanLine.fromJson((l as Map).cast<String, Object?>()),
        ],
        clinicGstRegistered: json['clinicGstRegistered'] as bool? ?? false,
      );
}
