import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/chart/chart_service.dart'
    show defaultAdultAgeYears;
import 'package:ampdent_mobile/features/plan/plan_dialogs.dart'
    show TextPromptDialog;
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chart_proposal.dart';
import 'dantai_strings.dart';
import 'note_teeth.dart';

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
/// after each change. A row whose tooth was corrected says so, and says
/// where the note still names the old tooth for as long as it does.
/// Test keys: `dantai-finding-<i>` (the row and its tick) and
/// `dantai-finding-tooth-<i>` (the button that corrects the tooth).
class ChartFindingsCard extends ConsumerWidget {
  /// Creates the card.
  const ChartFindingsCard({
    super.key,
    required this.review,
    required this.onChanged,
    this.note = _noNote,
    this.noteFields = const [],
  });

  static Map<String, String> _noNote() => const {};

  /// The findings under review.
  final ChartReview review;

  /// Called after a tick or a tooth number changed.
  final VoidCallback onChanged;

  /// The note as it would be saved now, by section key.
  final ValueGetter<Map<String, String>> note;

  /// The note's fields: the rows follow what is typed there.
  final Iterable<Listenable> noteFields;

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
      child: ListenableBuilder(
        listenable: Listenable.merge(noteFields),
        builder: (context, _) => _rows(context, notation),
      ),
    );
  }

  Widget _rows(BuildContext context, ToothNotation notation) {
    final text = note();
    return Column(
      children: [
        for (var i = 0; i < review.length; i++)
          _FindingTile(
            index: i,
            proposal: review.proposal(i),
            correction: review.correction(i),
            noteSections: switch (review.correction(i)) {
              final correction? => sectionsNaming(text, correction),
              null => const [],
            },
            notation: notation,
            included: review.isTicked(i),
            onChanged: (v) {
              review.tick(i, ticked: v);
              onChanged();
            },
            onChangeTooth: () => _changeTooth(context, notation, i),
          ),
      ],
    );
  }
}

class _FindingTile extends StatelessWidget {
  const _FindingTile({
    required this.index,
    required this.proposal,
    required this.correction,
    required this.noteSections,
    required this.notation,
    required this.included,
    required this.onChanged,
    required this.onChangeTooth,
  });

  final int index;
  final ChartProposal proposal;
  final ToothCorrection? correction;

  /// Sections of the note that still name the tooth as dictated.
  final List<String> noteSections;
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
      subtitle: said.isEmpty && proposal.caution == null && correction == null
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
                if (correction case final correction?)
                  Text(
                    noteSections.isEmpty
                        ? DantaiStrings.toothCorrected(
                            notation.formatPlain(correction.from),
                          )
                        : DantaiStrings.toothCorrectedNote(
                            notation.formatPlain(correction.from),
                            correction.from.storageKey,
                            noteSectionTitles(noteSections),
                          ),
                    key: ValueKey('dantai-finding-corrected-$index'),
                    style: noteSections.isEmpty
                        ? null
                        : TextStyle(color: AppColors.of(context).warning),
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

/// The headings of the note's [sections], as the review page shows them.
String noteSectionTitles(Iterable<String> sections) =>
    [for (final key in sections) caseSheetSectionByKey(key)?.title ?? key]
        .join(', ');

/// Asks before a note is saved that still names a tooth a finding was
/// corrected from. True when there is nothing to ask, or the dentist has
/// looked and saves the note as it reads (the number may belong to something
/// else); false to go back to the review page.
Future<bool> confirmNoteTeeth(
  BuildContext context, {
  required Map<String, String> note,
  required Iterable<ToothCorrection> corrections,
}) async {
  final teeth = <String>{};
  final sections = <String>{};
  for (final correction in corrections) {
    final naming = sectionsNaming(note, correction);
    if (naming.isEmpty) continue;
    teeth.add(correction.from.storageKey);
    sections.addAll(naming);
  }
  if (teeth.isEmpty) return true;
  return ConfirmSheet.show(
    context,
    title: DantaiStrings.noteTeethTitle(teeth.toList()),
    message: DantaiStrings.noteTeeth(noteSectionTitles(sections)),
    confirmLabel: DantaiStrings.noteTeethSave,
    cancelLabel: DantaiStrings.noteTeethCheck,
    icon: Icons.edit_note_outlined,
  );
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
