import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/chart/chart_service.dart'
    show defaultAdultAgeYears;
import 'package:ampdent_mobile/features/plan/plan_dialogs.dart'
    show TextPromptDialog;
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chart_proposal.dart';
import 'dantai_strings.dart';

/// Reads what the chart says for [patientId] and starts the review of the
/// [dictated] findings against it. Reads nothing when none was dictated.
Future<ChartReview> loadChartReview(
  WidgetRef ref,
  String patientId,
  List<DictatedFinding> dictated,
) async {
  if (dictated.isEmpty) return ChartReview.none();
  final patient = await ref.read(patientRepositoryProvider).getById(patientId);
  final chart = ref.read(chartRepositoryProvider);
  final now = ref.read(clockProvider)().toUtc();
  return ChartReview(
    dictated: dictated,
    states: chartStatesFor(
      ageYears: patient?.ageYears(now) ?? defaultAdultAgeYears,
      current: await chart.currentStates(patientId),
    ),
    onChart: await chart.findings(patientId),
  );
}

/// The dictated findings on the review page: one row per finding, with a
/// tick, the tooth in the clinic's notation, the dentist's own words and,
/// where the chart speaks against it, why the row arrived unticked. Ticks
/// and corrected tooth numbers are kept in [review]; [onChanged] is called
/// after each change.
/// Test keys: `dantai-finding-<i>` (the row and its tick) and
/// `dantai-finding-tooth-<i>` (the button that corrects the tooth).
class ChartFindingsCard extends ConsumerWidget {
  /// Creates the card.
  const ChartFindingsCard({
    super.key,
    required this.review,
    required this.onChanged,
  });

  /// The findings under review.
  final ChartReview review;

  /// Called after a tick or a tooth number changed.
  final VoidCallback onChanged;

  Future<void> _changeTooth(
    BuildContext context,
    ToothNotation notation,
    int i,
  ) async {
    final tooth = await askTooth(
      context,
      notation: notation,
      current: review.proposal(i).dictated.tooth,
    );
    if (tooth == null) return;
    review.setTooth(i, tooth);
    onChanged();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notation = ref.watch(notationProvider);
    return SectionCard(
      title: DantaiStrings.chartSection,
      subtitle: DantaiStrings.chartHint,
      child: Column(
        children: [
          for (var i = 0; i < review.length; i++)
            _FindingTile(
              index: i,
              proposal: review.proposal(i),
              notation: notation,
              included: review.isTicked(i),
              onChanged: (v) {
                review.tick(i, ticked: v);
                onChanged();
              },
              onChangeTooth: () => _changeTooth(context, notation, i),
            ),
        ],
      ),
    );
  }
}

class _FindingTile extends StatelessWidget {
  const _FindingTile({
    required this.index,
    required this.proposal,
    required this.notation,
    required this.included,
    required this.onChanged,
    required this.onChangeTooth,
  });

  final int index;
  final ChartProposal proposal;
  final ToothNotation notation;
  final bool included;
  final ValueChanged<bool> onChanged;
  final VoidCallback onChangeTooth;

  @override
  Widget build(BuildContext context) {
    final dictated = proposal.dictated;
    final said = dictated.said;
    return CheckboxListTile(
      key: ValueKey('dantai-finding-$index'),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: included,
      onChanged: (v) => onChanged(v ?? false),
      title: Text(
        DantaiStrings.chartFinding(
          notation.formatPlain(dictated.tooth),
          proposal.description,
          dictated.surfaces.isEmpty
              ? null
              : dictated.surfaces.labelFor(dictated.tooth),
        ),
      ),
      subtitle: said.isEmpty && proposal.caution == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (said.isNotEmpty) Text(DantaiStrings.youSaid(said)),
                if (proposal.caution != null)
                  Text(
                    DantaiStrings.chartCaution(proposal),
                    style: TextStyle(color: AppColors.of(context).warning),
                  ),
              ],
            ),
      secondary: IconButton(
        key: ValueKey('dantai-finding-tooth-$index'),
        tooltip: DantaiStrings.changeTooth,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: const Icon(Icons.edit_outlined),
        onPressed: onChangeTooth,
      ),
    );
  }
}

/// Asks for the tooth a finding belongs to, typed in the clinic's
/// [notation] and starting from [current]. Returns the tooth, or null when
/// the prompt was closed or what was typed is not a tooth (which is said
/// in a snackbar: a number that cannot be read changes nothing).
Future<ToothId?> askTooth(
  BuildContext context, {
  required ToothNotation notation,
  required ToothId current,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final typed = await TextPromptDialog.show(
    context,
    title: DantaiStrings.changeToothTitle,
    initial: notation.formatPlain(current),
    labelText: DantaiStrings.toothNumber,
    keyboardType: notation == ToothNotation.fdi
        ? TextInputType.number
        : TextInputType.text,
    fieldKey: const ValueKey('dantai-finding-tooth-field'),
    okKey: const ValueKey('dantai-finding-tooth-ok'),
  );
  if (typed == null) return null;
  final tooth = notation.tryParse(typed);
  if (tooth == null || tooth.isSupernumerary) {
    messenger.showSnackBar(
      SnackBar(content: Text(DantaiStrings.notATooth(typed))),
    );
    return null;
  }
  return tooth;
}
