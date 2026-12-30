part of 'dantai_session.dart';

/// Giving a dictation started from the home screen to the session of the
/// patient the dentist chose for it.
extension DantaiSessionHandoff on DantaiSessionNotifier {
  /// Whether the dictation can be given to a patient's session now: a
  /// draft is there, the microphone is off and every clip is in.
  bool get canHandOff =>
      _state.hasDraft &&
      _state.phase == DantaiPhase.idle &&
      _state.failure == null &&
      _clips.isEmpty;

  /// Gives the dictation away (to [take] of the chosen patient's session)
  /// and leaves this session empty. Null when [canHandOff] is false.
  Future<DantaiHandoff?> handOff() async {
    if (!canHandOff) return null;
    final handoff = DantaiHandoff(
      sessionId: _sessionId,
      sequence: _sequence,
      state: _state,
      dictatedAt: _dictatedAt,
    );
    await discard();
    return handoff;
  }

  /// Makes a dictation started from the home screen this patient's: what
  /// was heard and drafted is kept, under the same id on the usage meter,
  /// and the questions are worked out for this patient. Those the app
  /// decides itself (chief complaint, allergies, pregnancy) are dropped
  /// from the server's: it asked them without knowing the patient.
  Future<void> take(DantaiHandoff handoff) async {
    await discard();
    if (!_ref.mounted) return;
    _sessionId = handoff.sessionId;
    _sequence = handoff.sequence;
    final from = handoff.state;
    _heardAtStart = _heardAtDraft = from.transcript.length;
    _dictatedAt = handoff.dictatedAt;
    _keptClips = from.transcript.length;
    const own = {
      QuestionIds.chiefComplaint,
      QuestionIds.allergies,
      QuestionIds.pregnancy,
    };
    final fromServer = [
      for (final q in from.serverQuestions)
        if (!own.contains(q.id)) q,
    ];
    final context = await _patientContext();
    if (!_ref.mounted) return;
    _state = DantaiSessionState(
      transcript: from.transcript,
      draft: from.draft,
      spoken: from.spoken,
      hasDraft: from.hasDraft,
      speech: from.speech,
      drafts: from.drafts,
      serverQuestions: fromServer,
      questions: _questions(from.draft, context, fromServer),
      restoredFrom: from.restoredFrom,
      lostSpeech: from.lostSpeech,
    );
  }
}
