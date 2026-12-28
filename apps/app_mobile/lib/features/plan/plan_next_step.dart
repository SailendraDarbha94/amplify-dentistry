import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart' show OneLine;
import 'package:flutter/material.dart';

import 'plan_strings.dart';

/// What a plan that is not accepted yet waits for: the button at the bottom
/// of the builder.
enum PlanNextStep {
  /// Changes on the page are not saved.
  save,

  /// The patient needs a written estimate: there is none, or the plan or its
  /// GST changed since the last one.
  estimate,

  /// The estimate is the plan as it stands: the patient can sign.
  accept,

  /// Nothing yet: an empty plan, or its estimates are still loading.
  none;

  /// The step for a plan in this state. [estimateIsCurrent] is null while
  /// the estimates load.
  static PlanNextStep of({
    required bool dirty,
    required bool hasLines,
    required bool? estimateIsCurrent,
  }) {
    if (dirty) return save;
    if (!hasLines || estimateIsCurrent == null) return none;
    return estimateIsCurrent ? accept : estimate;
  }
}

/// The one thing to do next with the plan, in the thumb's reach: save it,
/// give the patient an estimate, have them sign. The menu still holds every
/// action.
class PlanNextStepButton extends StatelessWidget {
  /// Creates the button.
  const PlanNextStepButton({
    super.key,
    required this.step,
    required this.nextVersion,
    required this.onPressed,
  });

  /// The step.
  final PlanNextStep step;

  /// Version the next estimate gets.
  final int nextVersion;

  /// Takes the step; null while a write is in flight.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final (key, icon, label) = switch (step) {
      PlanNextStep.save => (
        'plan-save',
        Icons.save_outlined,
        context.strings.save,
      ),
      PlanNextStep.estimate => (
        'plan-next-estimate',
        Icons.request_quote_outlined,
        nextVersion == 1
            ? PlanStrings.createEstimate
            : PlanStrings.createEstimateVersion(nextVersion),
      ),
      PlanNextStep.accept => (
        'plan-next-accept',
        Icons.draw_outlined,
        PlanStrings.acceptAndSign,
      ),
      PlanNextStep.none => ('plan-save', Icons.save_outlined, 'Saved'),
    };
    return FilledButton.icon(
      key: ValueKey(key),
      onPressed: step == PlanNextStep.none ? null : onPressed,
      icon: Icon(icon),
      label: OneLine(label),
    );
  }
}
