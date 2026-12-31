import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/features/patients/patient_form_page.dart';
import 'package:ampdent_mobile/features/patients/patient_providers.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'dantai_providers.dart';
import 'dantai_session.dart';
import 'dantai_strings.dart';
import 'dantai_widgets.dart';
import 'kept_dictations_card.dart';
import 'patient_check_provider.dart';
import 'patient_pick.dart';

/// The dictation page: one large microphone button, what was heard, the
/// questions still open (shown, never spoken) and a way into the review.
/// Nothing on this page writes to the case file.
///
/// Opened from the home screen it has no patient yet: the dentist says the
/// name, picks the file from the matches, and the dictation moves to that
/// patient's page.
class DantaiPage extends ConsumerStatefulWidget {
  /// Creates the page for [patientId], or with null for a dictation whose
  /// patient is chosen afterwards.
  const DantaiPage({super.key, required this.patientId});

  /// The patient being dictated about; null until one is chosen.
  final String? patientId;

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

  /// Gives the dictation to [patient]'s session and opens their page.
  Future<void> _assign(Patient patient) async {
    final theirs = dantaiSessionProvider(patient.id);
    // The patient may have a dictation this launch has not read back yet.
    await ref.read(theirs.notifier).restored;
    if (!mounted) return;
    if (!ref.read(theirs).isEmpty) {
      final replace = await ConfirmSheet.show(
        context,
        title: DantaiStrings.replaceTitle(patient.displayName),
        message: DantaiStrings.replaceBody,
        confirmLabel: DantaiStrings.replaceConfirm,
        cancelLabel: DantaiStrings.replaceCancel,
        destructive: true,
      );
      if (!replace || !mounted) return;
    }
    final handoff = await _session.handOff();
    if (handoff == null) return;
    await ref.read(theirs.notifier).take(handoff);
    if (!mounted) return;
    context.pushReplacement('/patients/${patient.id}/dantai');
  }

  /// Opens the new-patient form filled in from what was [spoken]; once
  /// the dentist has saved it, the dictation goes to the new file.
  Future<void> _newPatient(SpokenIdentity spoken) async {
    final saved = await context.push<Patient>(
      '/patients/new',
      extra: NewPatientRequest(initial: newPatientFormFrom(spoken)),
    );
    if (saved != null && mounted) await _assign(saved);
  }

  @override
  Widget build(BuildContext context) {
    final patientId = widget.patientId;
    final state = ref.watch(dantaiSessionProvider(widget.patientId));
    final available = ref.watch(dantaiBackendProvider) != null;
    final listening = state.phase == DantaiPhase.listening;
    final working = state.phase == DantaiPhase.working;
    final message = _message(state, available);
    final wrongFile = patientId == null
        ? null
        : ref.watch(patientCheckProvider(patientId)).value;
    final patient = patientId == null
        ? null
        : ref.watch(patientProvider(patientId)).value;
    return Scaffold(
      appBar: AppBar(
        // Whose file the dictation goes to is on screen the whole time.
        title: patient == null
            ? const Text(DantaiStrings.name)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(DantaiStrings.name),
                  Text(
                    patient.displayName,
                    key: const ValueKey('dantai-patient-name'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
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
          if (state.lostSpeech > Duration.zero)
            NoticeCard(
              key: const ValueKey('dantai-lost-speech'),
              text: DantaiStrings.lostSpeech(state.lostSpeech),
              danger: true,
            ),
          if (state.restoredFrom != null && !state.isEmpty)
            NoticeCard(
              key: const ValueKey('dantai-restored'),
              text: DantaiStrings.restored(
                AppFormat.dateTime(state.restoredFrom!),
              ),
            ),
          if (wrongFile != null) PatientCheckCard(mismatch: wrongFile),
          // What an earlier dictation left waiting, found again from here.
          if (patientId == null && state.isEmpty) const KeptDictationsCard(),
          if (state.isEmpty && message == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Text(
                patientId == null
                    ? DantaiStrings.introHome
                    : DantaiStrings.intro,
              ),
            ),
          if (patientId == null && state.hasDraft) ...[
            PatientPickCard(
              onPick: _assign,
              onNew: _newPatient,
              enabled: !listening && !working && _session.canHandOff,
            ),
            const SizedBox(height: AppSpacing.md),
          ],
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
            if (patientId != null &&
                state.hasDraft &&
                !state.draft.isEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              BigActionButton(
                key: const ValueKey('dantai-review'),
                label: DantaiStrings.reviewDraft,
                icon: Icons.fact_check_outlined,
                onPressed: listening || working
                    ? null
                    : () => context.pushReplacement(
                        '/patients/$patientId/dantai/review',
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
