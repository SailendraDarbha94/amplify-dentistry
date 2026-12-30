import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:flutter/foundation.dart';

import 'kept_dictation.dart';

/// What the dictation page is doing.
enum DantaiPhase {
  /// Waiting for the dentist.
  idle,

  /// The microphone is on.
  listening,

  /// Clips are being transcribed or the draft is being written.
  working,
}

/// One dictation: what was heard, the draft made from it, the questions
/// still open and what the dentist changed on the review page. It never
/// touches the clinical tables; approval on the review page does. Until
/// then a copy waits on the phone (`dictation_store.dart`), so the app
/// being closed loses nothing that was already turned into text.
@immutable
class DantaiSessionState {
  /// Creates a state.
  const DantaiSessionState({
    this.phase = DantaiPhase.idle,
    this.transcript = const [],
    this.draft = const CaseDraft(),
    this.questions = const [],
    this.serverQuestions = const [],
    this.spoken = const SpokenIdentity(),
    this.skipped = const {},
    this.hasDraft = false,
    this.failure,
    this.micDenied = false,
    this.nothingHeard = false,
    this.speech = Duration.zero,
    this.drafts = 0,
    this.review = const ReviewEdits(),
    this.restoredFrom,
    this.lostSpeech = Duration.zero,
  });

  /// What the page is doing.
  final DantaiPhase phase;

  /// Text of each clip, in order.
  final List<String> transcript;

  /// The latest draft.
  final CaseDraft draft;

  /// Questions still open.
  final List<DraftQuestion> questions;

  /// The questions the server asked with the latest draft, before the
  /// app's own were put in front of them. Kept so that [questions] can be
  /// worked out again once the patient is known.
  final List<DraftQuestion> serverQuestions;

  /// The patient's name and age as dictated, for the wrong-file check.
  /// Held with the draft, never written to the record.
  final SpokenIdentity spoken;

  /// Questions the dentist skipped.
  final Set<String> skipped;

  /// Whether a draft has been written from [transcript].
  final bool hasDraft;

  /// The last request failed this way; the dictation is kept for a retry.
  final DantaiFailure? failure;

  /// Microphone access was refused.
  final bool micDenied;

  /// The last listening run heard no speech.
  final bool nothingHeard;

  /// Speech sent for recognition so far.
  final Duration speech;

  /// Drafts written so far.
  final int drafts;

  /// What the dentist changed on the review page.
  final ReviewEdits review;

  /// Set when this dictation was read back from the phone after the app
  /// had closed: when speech was last added to it. The pages say so until
  /// the dentist dictates again.
  final DateTime? restoredFrom;

  /// Speech that had been heard but not turned into text when the app
  /// closed. The audio is not kept, so that part is gone; the page says
  /// how much.
  final Duration lostSpeech;

  /// Everything heard, as one text.
  String get transcriptText => transcript.join(' ');

  /// Whether the dictation has reached the length one request may carry.
  bool get isFull =>
      transcriptText.length >= DraftRequest.maxTranscriptLength - 500;

  /// Whether there is anything to throw away.
  bool get isEmpty => transcript.isEmpty && !hasDraft;

  /// Returns a copy with the given fields replaced; [clearFailure] removes
  /// the failure, [clearRestored] what is said about a dictation read back
  /// ([restoredFrom], [lostSpeech]).
  DantaiSessionState copyWith({
    DantaiPhase? phase,
    List<String>? transcript,
    CaseDraft? draft,
    List<DraftQuestion>? questions,
    List<DraftQuestion>? serverQuestions,
    SpokenIdentity? spoken,
    Set<String>? skipped,
    bool? hasDraft,
    DantaiFailure? failure,
    bool clearFailure = false,
    bool? micDenied,
    bool? nothingHeard,
    Duration? speech,
    int? drafts,
    ReviewEdits? review,
    bool clearRestored = false,
  }) => DantaiSessionState(
    phase: phase ?? this.phase,
    transcript: transcript ?? this.transcript,
    draft: draft ?? this.draft,
    questions: questions ?? this.questions,
    serverQuestions: serverQuestions ?? this.serverQuestions,
    spoken: spoken ?? this.spoken,
    skipped: skipped ?? this.skipped,
    hasDraft: hasDraft ?? this.hasDraft,
    failure: clearFailure ? null : failure ?? this.failure,
    micDenied: micDenied ?? this.micDenied,
    nothingHeard: nothingHeard ?? this.nothingHeard,
    speech: speech ?? this.speech,
    drafts: drafts ?? this.drafts,
    review: review ?? this.review,
    restoredFrom: clearRestored ? null : restoredFrom,
    lostSpeech: clearRestored ? Duration.zero : lostSpeech,
  );
}

/// A dictation started from the home screen, on its way to the session of
/// the patient the dentist chose for it ([DantaiSessionNotifier.handOff],
/// [DantaiSessionNotifier.take]).
@immutable
class DantaiHandoff {
  /// Creates a handoff.
  const DantaiHandoff({
    required this.sessionId,
    required this.sequence,
    required this.state,
    this.dictatedAt,
  });

  /// Id of the dictation on the usage meter; it stays one dictation.
  final String sessionId;

  /// Number of the next clip.
  final int sequence;

  /// What was heard and drafted.
  final DantaiSessionState state;

  /// When speech was last added; the dictation is no newer for having
  /// been given to a patient.
  final DateTime? dictatedAt;
}
