part of 'dantai_session.dart';

/// Keeping an unapproved dictation on the phone, so that Android closing
/// the app in the background loses nothing that was already turned into
/// text: every change of the session is written to the [DictationStore],
/// and a session that starts empty reads back what was kept for its
/// patient. Approval and [DantaiSessionNotifier.discard] empty the session,
/// which removes the copy.
///
/// The audio is never written anywhere. Speech that was still waiting to
/// be sent when the app closed is gone, and the dentist is told how much
/// ([DantaiSessionState.lostSpeech]).
extension _Keeping on DantaiSessionNotifier {
  /// Reads back what the phone kept; called once from `build`.
  void _startKeeping() {
    final clinicId = _ref.read(currentClinicIdProvider);
    _clock = _ref.read(clockProvider);
    _keeper = clinicId == null
        ? null
        : DictationKeeper(
            _ref.read(dictationStoreProvider),
            clinicId,
            patientId,
          );
    _restoreDone = false;
    _restoring = _restore();
  }

  Future<void> _restore() async {
    try {
      final kept = await _keeper?.read(_clock());
      if (kept == null || !_ref.mounted || !_state.isEmpty) return;
      final context = await _patientContext();
      if (!_ref.mounted || !_state.isEmpty) return;
      _sessionId = kept.sessionId;
      _sequence = kept.sequence;
      _heardAtStart = kept.transcript.length;
      _heardAtDraft = kept.draftedClips;
      _dictatedAt = kept.dictatedAt;
      _keptClips = kept.transcript.length;
      _state = DantaiSessionState(
        transcript: kept.transcript,
        draft: kept.draft,
        spoken: kept.spoken,
        skipped: kept.skipped,
        hasDraft: kept.hasDraft,
        speech: kept.speech,
        drafts: kept.drafts,
        serverQuestions: kept.serverQuestions,
        review: kept.review,
        restoredFrom: kept.dictatedAt,
        lostSpeech: kept.unsent,
        // Text the draft has not seen: the notice offers to draft again.
        failure: kept.transcript.length > kept.draftedClips
            ? DantaiFailure.failed
            : null,
      );
      // The questions depend on the file as it is today, not as it was.
      if (patientId != null && kept.hasDraft) {
        _state = _state.copyWith(
          questions: _questions(kept.draft, context, kept.serverQuestions),
        );
      }
    } on Object catch (e) {
      DantaiSessionNotifier._log.warning(
        'a kept dictation was not read back (${e.runtimeType})',
      );
    } finally {
      _restoreDone = true;
    }
  }

  /// Keeps [next], or removes the copy when there is nothing left to keep.
  /// Nothing is written before the read at the start has finished, so an
  /// empty session never clears what it is about to read back.
  void _keep(DantaiSessionState next) {
    final keeper = _keeper;
    if (keeper == null || !_restoreDone) return;
    final unsent = _clips.fold(Duration.zero, (sum, c) => sum + c.duration);
    if (next.isEmpty && unsent == Duration.zero) {
      _dictatedAt = null;
      _keptClips = 0;
      keeper.keep(null);
      return;
    }
    if (_dictatedAt == null || next.transcript.length != _keptClips) {
      _dictatedAt = _clock().toUtc();
      _keptClips = next.transcript.length;
    }
    keeper.keep(
      KeptDictation(
        patientId: patientId,
        sessionId: _sessionId,
        sequence: _sequence,
        dictatedAt: _dictatedAt!,
        transcript: next.transcript,
        draft: next.draft,
        spoken: next.spoken,
        serverQuestions: next.serverQuestions,
        skipped: next.skipped,
        hasDraft: next.hasDraft,
        draftedClips: _heardAtDraft,
        speech: next.speech,
        drafts: next.drafts,
        unsent: unsent,
        review: next.review,
      ),
    );
  }
}
