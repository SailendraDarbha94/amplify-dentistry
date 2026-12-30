import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/prescriptions/prescription_providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dantai_providers.dart';
import 'dantai_session_state.dart';
import 'dictation_store.dart';
import 'kept_dictation.dart';
import 'microphone.dart';

export 'dantai_session_state.dart';

part 'dantai_session_handoff.dart';
part 'dantai_session_keeping.dart';

/// The dictation of one patient, by patient id. Kept alive between the
/// dictation and the review page, and on the phone between launches
/// (`dantai_session_keeping.dart`); [DantaiSessionNotifier.discard] or an
/// approval ends it. The key null is the dictation started from the home
/// screen, before the dentist has chosen whose file it goes to.
final dantaiSessionProvider =
    NotifierProvider.family<DantaiSessionNotifier, DantaiSessionState, String?>(
      DantaiSessionNotifier.new,
    );

/// Runs a dictation: microphone audio is cut into clips at pauses, each clip
/// is transcribed in order, and when the dentist stops (or falls silent)
/// the whole transcript is drafted. A clip that could not be sent stays
/// queued, so a lost connection loses nothing that was said.
class DantaiSessionNotifier extends Notifier<DantaiSessionState> {
  /// Creates the notifier for [patientId].
  DantaiSessionNotifier(this.patientId);

  static const Logger _log = Logger('dantai');

  /// The patient the dictation is about; null until one is chosen for a
  /// dictation started from the home screen.
  final String? patientId;

  /// Loudness of the microphone, 0 to 1, for the meter.
  final ValueNotifier<double> level = ValueNotifier<double>(0);

  final UtteranceSegmenter _segmenter = UtteranceSegmenter();
  final List<SpeechClip> _clips = [];
  StreamSubscription<Uint8List>? _audio;
  String _sessionId = newId();
  int _sequence = 0;
  Future<void>? _draining;
  bool _stopping = false;
  late Microphone _microphone;

  /// Keeping the dictation on the phone (`dantai_session_keeping.dart`):
  /// the keeper (null without a clinic), the read at the start, when
  /// speech was last added and how many clips had been heard by then.
  DictationKeeper? _keeper;
  Future<void> _restoring = Future<void>.value();
  bool _restoreDone = false;
  DateTime Function() _clock = DateTime.now;
  DateTime? _dictatedAt;
  int _keptClips = 0;

  // For the part file: `ref` and `state` are protected.
  Ref get _ref => ref;
  DantaiSessionState get _state => state;
  set _state(DantaiSessionState value) => state = value;

  /// Clips heard when the microphone was last turned on, and when the last
  /// draft was written: a run that adds nothing says so and drafts nothing.
  int _heardAtStart = 0;
  int _heardAtDraft = 0;

  /// Id of this dictation on the usage meter.
  String get sessionId => _sessionId;

  @override
  DantaiSessionState build() {
    // Read here: a dispose callback may not use the ref.
    final microphone = _microphone = ref.read(microphoneProvider);
    ref.onDispose(() {
      unawaited(_audio?.cancel());
      unawaited(microphone.stop());
      level.dispose();
    });
    // What the phone kept of an unapproved dictation is read back, and
    // from then on every change is kept.
    listenSelf((_, next) => _keep(next));
    _startKeeping();
    return const DantaiSessionState();
  }

  /// Completes once what the phone kept of this dictation has been read
  /// back; whoever is about to review or replace it waits for this.
  Future<void> get restored => _restoring;

  /// Turns the microphone on.
  Future<void> start() async {
    await _restoring;
    if (state.phase != DantaiPhase.idle || state.isFull) return;
    if (ref.read(dantaiBackendProvider) == null) {
      state = state.copyWith(failure: DantaiFailure.notAllowed);
      return;
    }
    final microphone = _microphone;
    if (!await microphone.requestPermission()) {
      state = state.copyWith(micDenied: true);
      return;
    }
    state = state.copyWith(
      phase: DantaiPhase.listening,
      clearFailure: true,
      micDenied: false,
      nothingHeard: false,
      clearRestored: true,
    );
    _segmenter.resume();
    _heardAtStart = state.transcript.length;
    final Stream<Uint8List> stream;
    try {
      stream = await microphone.start();
    } on Object catch (e) {
      _log.warning('microphone did not start (${e.runtimeType})');
      state = state.copyWith(phase: DantaiPhase.idle, micDenied: true);
      return;
    }
    // The stream ending by itself (a phone call takes the microphone) or
    // failing is treated like the stop button: what was said is drafted.
    _audio = stream.listen(
      _onAudio,
      onError: (Object _) => unawaited(stop()),
      onDone: () => unawaited(stop()),
    );
  }

  void _onAudio(Uint8List bytes) {
    if (state.phase != DantaiPhase.listening) return;
    for (final event in _segmenter.add(bytes)) {
      switch (event) {
        case SpeechSegment():
          _queue(event);
          unawaited(_drain());
        case SilenceTimeout():
          unawaited(stop());
      }
    }
    level.value = _segmenter.level;
  }

  void _queue(SpeechSegment segment) {
    final clinicId = ref.read(currentClinicIdProvider);
    if (clinicId == null) return;
    _clips.add(
      SpeechClip(
        clinicId: clinicId,
        sessionId: _sessionId,
        sequence: _sequence++,
        wav: wavFromPcm16(segment.pcm),
        duration: segment.duration,
      ),
    );
  }

  /// Turns the microphone off, transcribes what is left and writes the
  /// draft.
  Future<void> stop() async {
    // A page being torn down calls this; the session may already be gone.
    if (!ref.mounted) return;
    if (state.phase != DantaiPhase.listening || _stopping) return;
    _stopping = true;
    try {
      _stopListening();
      await _microphone.stop();
      level.value = 0;
      final last = _segmenter.flush();
      if (last != null) _queue(last);
      state = state.copyWith(phase: DantaiPhase.working);
      await _finish();
    } finally {
      _stopping = false;
    }
  }

  /// Detaches from the microphone stream. The cancellation is not awaited:
  /// no audio is delivered after the call, and the future it returns can
  /// belong to another zone.
  void _stopListening() {
    unawaited(_audio?.cancel());
    _audio = null;
  }

  /// Sends every queued clip, then writes the draft if anything new was
  /// heard since the last one.
  Future<void> _finish() async {
    while (_clips.isNotEmpty && ref.mounted && state.failure == null) {
      await _drain();
    }
    if (!ref.mounted || state.failure != null) return;
    final heard = state.transcript.length;
    if (heard == _heardAtDraft) {
      // Nothing new was said: the draft on screen is still the draft.
      state = state.copyWith(
        phase: DantaiPhase.idle,
        nothingHeard: heard == _heardAtStart,
      );
      return;
    }
    await _draft();
  }

  /// Sends the queued clips in order; a second call while one runs joins
  /// it. A clip leaves the queue only once its text is in; on a failure the
  /// rest stay for [retry].
  Future<void> _drain() =>
      _draining ??= _sendQueued().whenComplete(() => _draining = null);

  Future<void> _sendQueued() async {
    final backend = ref.read(dantaiBackendProvider);
    if (backend == null) {
      await _fail(DantaiFailure.notAllowed);
      return;
    }
    try {
      while (_clips.isNotEmpty && ref.mounted) {
        final clip = _clips.first;
        final heard = await backend.transcribe(clip);
        if (!ref.mounted) return;
        _clips.removeAt(0);
        state = state.copyWith(
          transcript: heard.text.isEmpty
              ? state.transcript
              : [...state.transcript, heard.text],
          speech: state.speech + clip.duration,
        );
      }
    } on DantaiException catch (e) {
      if (ref.mounted) await _fail(e.kind);
    }
  }

  Future<void> _draft() async {
    final backend = ref.read(dantaiBackendProvider);
    final clinicId = ref.read(currentClinicIdProvider);
    if (backend == null || clinicId == null) return;
    state = state.copyWith(phase: DantaiPhase.working, clearFailure: true);
    try {
      final context = await _patientContext();
      final drugs = await ref.read(drugsProvider.future);
      final result = await backend.draft(
        DraftRequest(
          clinicId: clinicId,
          sessionId: _sessionId,
          transcript: state.transcriptText,
          context: context,
          skippedQuestionIds: state.skipped.toList()..sort(),
          drugNames: {for (final d in drugs) d.genericName}.toList(),
        ),
      );
      if (!ref.mounted) return;
      _heardAtDraft = state.transcript.length;
      state = state.copyWith(
        phase: DantaiPhase.idle,
        draft: result.draft,
        spoken: result.spoken,
        hasDraft: true,
        drafts: state.drafts + 1,
        serverQuestions: result.questions,
        // Without a patient nothing is asked yet: what is still needed
        // depends on whose file it is.
        questions: patientId == null
            ? const []
            : _questions(result.draft, context, result.questions),
      );
    } on DantaiException catch (e) {
      if (ref.mounted) await _fail(e.kind);
    }
  }

  /// The questions to show: the app's own for this patient, then the
  /// server's.
  List<DraftQuestion> _questions(
    CaseDraft draft,
    PatientContext context,
    List<DraftQuestion> fromServer,
  ) => openQuestions(
    own: requiredQuestions(
      draft: draft,
      context: context,
      skipped: state.skipped,
    ),
    fromServer: fromServer,
    skipped: state.skipped,
  );

  /// What the server is told about the patient; nothing while no patient
  /// is chosen.
  Future<PatientContext> _patientContext() async {
    final id = patientId;
    if (id == null) return const PatientContext();
    final patient = await ref.read(patientRepositoryProvider).getById(id);
    final history = await ref
        .read(clinicalRepositoryProvider)
        .latestMedicalHistory(id);
    if (patient == null) return const PatientContext();
    return patientContextOf(patient, history, ref.read(clockProvider)());
  }

  /// Stops the microphone if it is on and records the failure; the
  /// dictation and the unsent clips are kept.
  Future<void> _fail(DantaiFailure kind) async {
    if (state.phase == DantaiPhase.listening) {
      _stopListening();
      await _microphone.stop();
      level.value = 0;
      final last = _segmenter.flush();
      if (last != null) _queue(last);
    }
    if (!ref.mounted) return;
    state = state.copyWith(phase: DantaiPhase.idle, failure: kind);
  }

  /// Tries again after a failure: sends the clips still queued, then
  /// writes the draft.
  Future<void> retry() async {
    if (state.phase != DantaiPhase.idle || state.failure == null) return;
    state = state.copyWith(phase: DantaiPhase.working, clearFailure: true);
    await _finish();
  }

  /// Dismisses a question; it is not asked again in this dictation.
  void skip(String questionId) {
    state = state.copyWith(
      skipped: {...state.skipped, questionId},
      questions: [
        for (final q in state.questions)
          if (q.id != questionId) q,
      ],
    );
  }

  /// Takes what the dentist changed on the review page, to be kept with
  /// the dictation.
  void review(ReviewEdits edits) {
    if (!ref.mounted || edits == state.review) return;
    state = state.copyWith(review: edits);
  }

  /// Throws the dictation away (also after an approval): nothing of it
  /// stays on the phone.
  Future<void> discard() async {
    await _restoring;
    _stopListening();
    await _microphone.stop();
    _segmenter.flush();
    _clips.clear();
    _sessionId = newId();
    _sequence = 0;
    _heardAtStart = 0;
    _heardAtDraft = 0;
    level.value = 0;
    if (ref.mounted) state = const DantaiSessionState();
  }
}
