import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'dantai_strings.dart';
import 'history_changes.dart';

/// A message above the dictation: why dantAI cannot start, or what went
/// wrong, with an optional action.
class NoticeCard extends StatelessWidget {
  /// Creates a notice.
  const NoticeCard({
    super.key,
    required this.text,
    this.danger = false,
    this.action,
  });

  /// The message.
  final String text;

  /// Whether it reports an error.
  final bool danger;

  /// Button under the message.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final tone = danger ? colors.danger : colors.warning;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: AppRadii.mdAll,
        border: Border.all(color: tone),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text),
          if (action != null)
            Align(alignment: Alignment.centerRight, child: action),
        ],
      ),
    );
  }
}

/// The questions still open. They are only shown: the dentist answers by
/// dictating, or skips one.
class QuestionsCard extends StatelessWidget {
  /// Creates the card.
  const QuestionsCard({
    super.key,
    required this.questions,
    required this.onSkip,
  });

  /// Open questions.
  final List<DraftQuestion> questions;

  /// Called with the id of a skipped question.
  final ValueChanged<String> onSkip;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: DantaiStrings.questionsTitle,
    subtitle: DantaiStrings.questionsHint,
    child: Column(
      children: [
        for (final q in questions)
          Row(
            key: ValueKey('dantai-question-${q.id}'),
            children: [
              Expanded(
                child: Text(
                  q.text,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TextButton(
                key: ValueKey('dantai-skip-${q.id}'),
                style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                onPressed: () => onSkip(q.id),
                child: const Text(DantaiStrings.skip),
              ),
            ],
          ),
      ],
    ),
  );
}

/// What the draft holds, at a glance.
class DraftSummaryCard extends StatelessWidget {
  /// Creates the card.
  const DraftSummaryCard({super.key, required this.draft});

  /// The draft.
  final CaseDraft draft;

  @override
  Widget build(BuildContext context) {
    final history =
        draft.history.answers.length +
        draft.history.allergies.length +
        draft.history.medications.length;
    final chief = draft.note['chiefComplaint'];
    return SectionCard(
      title: DantaiStrings.draftTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (chief != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(chief, maxLines: 3, overflow: TextOverflow.ellipsis),
            ),
          if (draft.isEmpty)
            const Text('Nothing for the case file yet.')
          else
            Wrap(
              key: const ValueKey('dantai-summary'),
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                if (draft.note.isNotEmpty)
                  StatusBadge(
                    label:
                        'Note: ${DantaiStrings.count(draft.note.length, 'section', 'sections')}',
                  ),
                if (draft.findings.isNotEmpty)
                  StatusBadge(
                    label:
                        'Chart: ${DantaiStrings.count(draft.findings.length, 'finding', 'findings')}',
                  ),
                if (history > 0)
                  StatusBadge(
                    label:
                        'History: ${DantaiStrings.count(history, 'item', 'items')}',
                  ),
                if (draft.prescription.isNotEmpty)
                  StatusBadge(
                    label:
                        'Prescription: ${DantaiStrings.count(draft.prescription.length, 'drug', 'drugs')}',
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// The microphone button: 88 dp, usable with a gloved thumb. A ring around
/// it follows the loudness while listening.
class MicButton extends StatelessWidget {
  /// Creates the button.
  const MicButton({
    super.key,
    required this.level,
    required this.listening,
    required this.working,
    required this.onPressed,
  });

  /// Loudness, 0 to 1.
  final ValueListenable<double> level;

  /// The microphone is on.
  final bool listening;

  /// A request is running.
  final bool working;

  /// Tap handler; null disables the button.
  final VoidCallback? onPressed;

  static const double _size = 88;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = listening ? scheme.error : scheme.primary;
    return SizedBox(
      width: _size + 24,
      height: _size + 24,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (listening)
            ValueListenableBuilder<double>(
              valueListenable: level,
              builder: (context, value, _) => Container(
                width: _size + 24 * value,
                height: _size + 24 * value,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(alpha: 0.2),
                ),
              ),
            ),
          SizedBox(
            width: _size,
            height: _size,
            child: FilledButton(
              key: const ValueKey('dantai-mic'),
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                padding: EdgeInsets.zero,
                backgroundColor: color,
                foregroundColor: listening ? scheme.onError : scheme.onPrimary,
              ),
              onPressed: onPressed,
              child: working
                  ? SizedBox(
                      width: 32,
                      height: 32,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: scheme.onSurface,
                      ),
                    )
                  : Icon(listening ? Icons.stop : Icons.mic, size: 40),
            ),
          ),
        ],
      ),
    );
  }
}

/// A ticked or unticked medical-history change on the review page.
class HistoryChangeTile extends StatelessWidget {
  /// Creates the tile.
  const HistoryChangeTile({
    super.key,
    required this.change,
    required this.included,
    required this.onChanged,
  });

  /// The change.
  final HistoryChange change;

  /// Whether it is ticked.
  final bool included;

  /// Called when the tick changes.
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    key: ValueKey('dantai-history-${change.id}'),
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    value: included,
    onChanged: (v) => onChanged(v ?? false),
    title: Text(change.label),
    subtitle: change.removes
        ? Text(
            'Tick only if the file is wrong.',
            style: TextStyle(color: AppColors.of(context).warning),
          )
        : null,
  );
}

/// The wrong-file warning: the dictation names someone other than the
/// patient whose file is open.
class PatientCheckCard extends StatelessWidget {
  /// Creates the warning for [mismatch].
  const PatientCheckCard({super.key, required this.mismatch});

  /// What differs.
  final PatientMismatch mismatch;

  @override
  Widget build(BuildContext context) => NoticeCard(
    key: const ValueKey('dantai-patient-check'),
    text:
        '${DantaiStrings.patientCheck(mismatch)}\n'
        '${DantaiStrings.patientCheckHint}',
  );
}
