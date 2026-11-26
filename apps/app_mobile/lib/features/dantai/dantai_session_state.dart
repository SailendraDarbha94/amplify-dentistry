import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:flutter/foundation.dart';

/// What the dictation page is doing.
enum DantaiPhase {
  /// Waiting for the dentist.
  idle,

  /// The microphone is on.
  listening,

  /// Clips are being transcribed or the draft is being written.
  working,
}

/// One dictation for one patient, held in memory only: what was heard, the
/// draft made from it and the questions still open. It never touches the
/// clinical tables; approval on the review page does.
@immutable
class DantaiSessionState {
  /// Creates a state.
  const DantaiSessionState({
    this.phase = DantaiPhase.idle,
    this.transcript = const [],
    this.draft = const CaseDraft(),
    this.questions = const [],
    this.skipped = const {},
    this.hasDraft = false,
    this.failure,
    this.micDenied = false,
    this.nothingHeard = false,
    this.speech = Duration.zero,
    this.drafts = 0,
  });

  /// What the page is doing.
  final DantaiPhase phase;

  /// Text of each clip, in order.
  final List<String> transcript;

  /// The latest draft.
  final CaseDraft draft;

  /// Questions still open.
  final List<DraftQuestion> questions;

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

  /// Everything heard, as one text.
  String get transcriptText => transcript.join(' ');

  /// Whether the dictation has reached the length one request may carry.
  bool get isFull =>
      transcriptText.length >= DraftRequest.maxTranscriptLength - 500;

  /// Whether there is anything to throw away.
  bool get isEmpty => transcript.isEmpty && !hasDraft;

  /// Returns a copy with the given fields replaced; [clearFailure] removes
  /// the failure.
  DantaiSessionState copyWith({
    DantaiPhase? phase,
    List<String>? transcript,
    CaseDraft? draft,
    List<DraftQuestion>? questions,
    Set<String>? skipped,
    bool? hasDraft,
    DantaiFailure? failure,
    bool clearFailure = false,
    bool? micDenied,
    bool? nothingHeard,
    Duration? speech,
    int? drafts,
  }) => DantaiSessionState(
    phase: phase ?? this.phase,
    transcript: transcript ?? this.transcript,
    draft: draft ?? this.draft,
    questions: questions ?? this.questions,
    skipped: skipped ?? this.skipped,
    hasDraft: hasDraft ?? this.hasDraft,
    failure: clearFailure ? null : failure ?? this.failure,
    micDenied: micDenied ?? this.micDenied,
    nothingHeard: nothingHeard ?? this.nothingHeard,
    speech: speech ?? this.speech,
    drafts: drafts ?? this.drafts,
  );
}
