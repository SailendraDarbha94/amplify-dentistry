import 'package:ampdent_mobile/features/prescriptions/rx_model.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';

import 'dantai_review_model.dart';

/// One case-sheet section on the review page: a tick and the editable text.
class NoteSectionField extends StatelessWidget {
  /// Creates the field.
  const NoteSectionField({
    super.key,
    required this.sectionKey,
    required this.title,
    required this.controller,
    required this.included,
    required this.onIncluded,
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

  @override
  Widget build(BuildContext context) => Padding(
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
          child: TextField(
            key: ValueKey('dantai-note-$sectionKey'),
            controller: controller,
            enabled: included,
            minLines: 1,
            maxLines: 8,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: title),
          ),
        ),
      ],
    ),
  );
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
