import 'package:ampdent_mobile/features/plan/plan_next_step.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  PlanNextStep step({
    bool dirty = false,
    bool hasLines = true,
    bool? estimateIsCurrent = true,
  }) => PlanNextStep.of(
    dirty: dirty,
    hasLines: hasLines,
    estimateIsCurrent: estimateIsCurrent,
  );

  test('changes are saved before anything else', () {
    expect(step(dirty: true), PlanNextStep.save);
    expect(step(dirty: true, hasLines: false), PlanNextStep.save);
    expect(step(dirty: true, estimateIsCurrent: null), PlanNextStep.save);
  });

  test('the patient signs only an estimate that is the plan', () {
    expect(step(), PlanNextStep.accept);
    expect(step(estimateIsCurrent: false), PlanNextStep.estimate);
  });

  test('an empty plan, or one still loading, offers nothing', () {
    expect(step(hasLines: false), PlanNextStep.none);
    expect(step(estimateIsCurrent: null), PlanNextStep.none);
  });
}
