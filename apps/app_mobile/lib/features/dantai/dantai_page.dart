import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'dantai_providers.dart';
import 'dantai_session.dart';
import 'dantai_strings.dart';
import 'dantai_widgets.dart';

/// The dictation page: one large microphone button, what was heard, the
/// questions still open (shown, never spoken) and a way into the review.
/// Nothing on this page writes to the case file.
class DantaiPage extends ConsumerStatefulWidget {
  /// Creates the page for [patientId].
  const DantaiPage({super.key, required this.patientId});

  /// The patient being dictated about.
  final String patientId;

  @override
  ConsumerState<DantaiPage> createState() => _DantaiPageState();
}

class _DantaiPageState extends ConsumerState<DantaiPage> {
  late final DantaiSessionNotifier _session = ref.read(
    dantaiSessionProvider(widget.patientId).notifier,
  );

  @override
  void dispose() {
    // Leaving the page turns the microphone off; the dictation stays for
    // when the dentist comes back.
    _session.stop();
    super.dispose();
  }

  Future<void> _confirmDiscard() async {
    final s = context.strings;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(DantaiStrings.discard),
        content: const Text(DantaiStrings.discardBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            key: const ValueKey('dantai-discard-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (yes == true) await _session.discard();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(dantaiSessionProvider(widget.patientId));
    final available = ref.watch(dantaiBackendProvider) != null;
    final listening = state.phase == DantaiPhase.listening;
    final working = state.phase == DantaiPhase.working;
    final message = _message(state, available);
    return Scaffold(
      appBar: AppBar(
        title: const Text(DantaiStrings.name),
        actions: [
          if (!state.isEmpty)
            IconButton(
              key: const ValueKey('dantai-discard'),
              tooltip: DantaiStrings.discard,
              icon: const Icon(Icons.delete_outline),
              onPressed: working ? null : _confirmDiscard,
            ),
        ],
      ),
      body: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          if (message != null)
            NoticeCard(
              key: const ValueKey('dantai-notice'),
              text: message.$1,
              danger: message.$2,
              action: state.failure != null && available
                  ? TextButton(
                      key: const ValueKey('dantai-retry'),
                      onPressed: working ? null : _session.retry,
                      child: const Text('Try again'),
                    )
                  : null,
            ),
          if (state.isEmpty && message == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Text(DantaiStrings.intro),
            ),
          if (state.questions.isNotEmpty) ...[
            QuestionsCard(questions: state.questions, onSkip: _session.skip),
            const SizedBox(height: AppSpacing.md),
          ],
          if (state.hasDraft) ...[
            DraftSummaryCard(draft: state.draft),
            const SizedBox(height: AppSpacing.md),
          ],
          if (state.transcript.isNotEmpty)
            SectionCard(
              title: DantaiStrings.heardTitle,
              child: Text(
                state.transcriptText,
                key: const ValueKey('dantai-transcript'),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: AppSpacing.screenPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MicButton(
              level: _session.level,
              listening: listening,
              working: working,
              onPressed: !available || working || (state.isFull && !listening)
                  ? null
                  : (listening ? _session.stop : _session.start),
            ),
            const SizedBox(height: AppSpacing.sm),
            // No invitation to tap a microphone that cannot start.
            if (available)
              Text(
                listening
                    ? DantaiStrings.listening
                    : working
                    ? DantaiStrings.writingDraft
                    : DantaiStrings.tapToDictate,
                key: const ValueKey('dantai-mic-label'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            if (state.hasDraft && !state.draft.isEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              BigActionButton(
                key: const ValueKey('dantai-review'),
                label: DantaiStrings.reviewDraft,
                icon: Icons.fact_check_outlined,
                onPressed: listening || working
                    ? null
                    : () => context.pushReplacement(
                        '/patients/${widget.patientId}/dantai/review',
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The notice to show, with whether it is an error, or null.
  (String, bool)? _message(DantaiSessionState state, bool available) {
    if (!available) return (DantaiStrings.needsAccount, false);
    final failure = state.failure;
    if (failure != null) {
      return (DantaiStrings.failure(failure), failure != DantaiFailure.offline);
    }
    if (state.micDenied) return (DantaiStrings.micDenied, true);
    if (state.isFull) return (DantaiStrings.dictationFull, false);
    if (state.nothingHeard) return (DantaiStrings.nothingHeard, false);
    return null;
  }
}
