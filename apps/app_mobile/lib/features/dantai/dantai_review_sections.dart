import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/prescriptions/rx_model.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';

import 'dantai_review_model.dart';
import 'dantai_strings.dart';
import 'dantai_widgets.dart';
import 'history_changes.dart';

/// One case-sheet section on the review page: a tick and the editable text.
/// Under a section the dentist corrected, the text a later dictation gave
/// it is offered ([newer]); the correction stays in the field until the
/// dentist chooses.
class NoteSectionField extends StatelessWidget {
  /// Creates the field.
  const NoteSectionField({
    super.key,
    required this.sectionKey,
    required this.title,
    required this.controller,
    required this.included,
    required this.onIncluded,
    this.newer,
    this.onNewer,
  });

  /// Terminology section key.
  final String sectionKey;

  /// Section heading.
  final String title;

  /// The text.
  final TextEditingController controller;

  /// Whether the section is saved on approval.
  final bool included;

  /// Called when the tick changes.
  final ValueChanged<bool> onIncluded;

  /// What a later draft says in this section, when it differs from the
  /// text the dentist corrected; null when there is nothing to offer.
  final String? newer;

  /// Called with true to put [newer] in the field, false to keep the
  /// correction.
  final ValueChanged<bool>? onNewer;

  @override
  Widget build(BuildContext context) {
    final newer = this.newer;
    final field = TextField(
      key: ValueKey('dantai-note-$sectionKey'),
      controller: controller,
      enabled: included,
      minLines: 1,
      maxLines: 8,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(labelText: title),
    );
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 48,
            height: 56,
            child: Checkbox(
              key: ValueKey('dantai-note-tick-$sectionKey'),
              value: included,
              onChanged: (v) => onIncluded(v ?? false),
            ),
          ),
          Expanded(
            child: newer == null
                ? field
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      field,
                      _NewerDraft(
                        sectionKey: sectionKey,
                        text: newer,
                        onChosen: onNewer,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// The text a later draft has for a section the dentist corrected, with
/// the choice between it and the correction.
class _NewerDraft extends StatelessWidget {
  const _NewerDraft({
    required this.sectionKey,
    required this.text,
    required this.onChosen,
  });

  final String sectionKey;
  final String text;
  final ValueChanged<bool>? onChosen;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final style = TextButton.styleFrom(minimumSize: const Size(64, 48));
    return Container(
      key: ValueKey('dantai-note-newer-$sectionKey'),
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: colors.warning.withValues(alpha: 0.12),
        borderRadius: AppRadii.mdAll,
        border: Border.all(color: colors.warning),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            DantaiStrings.newerDraft,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(text),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                key: ValueKey('dantai-note-keep-$sectionKey'),
                style: style,
                onPressed: () => onChosen?.call(false),
                child: const Text(DantaiStrings.keepMine),
              ),
              TextButton(
                key: ValueKey('dantai-note-use-$sectionKey'),
                style: style,
                onPressed: () => onChosen?.call(true),
                child: const Text(DantaiStrings.useNewer),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One dictated prescription line on the review page: the matched drug and
/// what would be prescribed, with the parts taken from the drug list
/// marked, or why the line is not carried over.
class RxProposalTile extends StatelessWidget {
  /// Creates the tile.
  const RxProposalTile({
    super.key,
    required this.index,
    required this.proposal,
    required this.included,
    required this.onChanged,
  });

  /// Position in the draft.
  final int index;

  /// The proposal.
  final RxProposal proposal;

  /// Whether the line goes on to the prescription.
  final bool included;

  /// Called when the tick changes.
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final line = proposal.line;
    final dictated = proposal.dictated;
    if (line == null) {
      return ListTile(
        key: ValueKey('dantai-rx-$index'),
        contentPadding: EdgeInsets.zero,
        leading: SizedBox(
          width: 48,
          height: 48,
          child: Icon(Icons.info_outline, color: colors.warning),
        ),
        title: Text([dictated.drug, ?dictated.strength].join(' ')),
        subtitle: Text(
          proposal.blocked ?? '',
          style: TextStyle(color: colors.warning),
        ),
      );
    }
    final defaults = proposal.fromDrugList;
    final days = line.durationDays == 1 ? '1 day' : '${line.durationDays} days';
    return CheckboxListTile(
      key: ValueKey('dantai-rx-$index'),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: included,
      onChanged: (v) => onChanged(v ?? false),
      title: Text(
        '${drugFormLabel(line.form)} ${line.genericName} ${line.strength}'
            .trim(),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              line.dose,
              line.frequency,
              days,
              if (line.instructions.isNotEmpty) line.instructions,
            ].join('  |  '),
          ),
          if (defaults.isNotEmpty)
            Text(
              'Not dictated, from the drug list: ${defaults.join(', ')}. '
              'Check before issuing.',
              style: TextStyle(color: colors.warning),
            ),
        ],
      ),
    );
  }
}

/// What was heard, folded away under the draft it was written from.
class HeardTile extends StatelessWidget {
  /// Creates the tile for [transcript].
  const HeardTile({super.key, required this.transcript});

  /// Everything heard so far.
  final String transcript;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: const ValueKey('dantai-review-transcript'),
    tilePadding: EdgeInsets.zero,
    title: const Text(DantaiStrings.heardTitle),
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Text(transcript),
        ),
      ),
    ],
  );
}

/// The medical-history section: what stays out of the history and why
/// ([warnings]), then each change with its tick.
class HistoryChangesCard extends StatelessWidget {
  /// Creates the card.
  const HistoryChangesCard({
    super.key,
    required this.changes,
    required this.warnings,
    required this.ticked,
    required this.onChanged,
  });

  /// Changes the dictation makes to the history on file.
  final List<HistoryChange> changes;

  /// Notices above them.
  final List<String> warnings;

  /// Ids of the ticked changes.
  final Set<String> ticked;

  /// Called with a change's id and its new tick.
  final void Function(String id, bool ticked) onChanged;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: DantaiStrings.historySection,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final w in warnings) NoticeCard(text: w),
        for (final c in changes)
          HistoryChangeTile(
            change: c,
            included: ticked.contains(c.id),
            onChanged: (v) => onChanged(c.id, v),
          ),
      ],
    ),
  );
}

/// The prescription section: each dictated line with its tick, and what
/// becomes of it.
class RxProposalsCard extends StatelessWidget {
  /// Creates the card.
  const RxProposalsCard({
    super.key,
    required this.proposals,
    required this.unticked,
    required this.onChanged,
  });

  /// The lines, in dictated order.
  final List<RxProposal> proposals;

  /// Places of the unticked lines.
  final Set<int> unticked;

  /// Called with a line's place and its new tick.
  final void Function(int index, bool ticked) onChanged;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: DantaiStrings.rxSection,
    subtitle: DantaiStrings.rxHint,
    child: Column(
      children: [
        for (final (i, proposal) in proposals.indexed)
          RxProposalTile(
            index: i,
            proposal: proposal,
            included: !unticked.contains(i),
            onChanged: (v) => onChanged(i, v),
          ),
      ],
    ),
  );
}

/// Asks before saving to a file the dictation does not seem to be about.
Future<bool> confirmPatient(BuildContext context, PatientMismatch wrongFile) =>
    ConfirmSheet.show(
      context,
      title: DantaiStrings.patientCheckConfirmTitle(wrongFile.fileName),
      message: DantaiStrings.patientCheck(wrongFile),
      confirmLabel: DantaiStrings.patientCheckConfirm,
      cancelLabel: DantaiStrings.patientCheckCancel,
      icon: Icons.person_search_outlined,
    );
