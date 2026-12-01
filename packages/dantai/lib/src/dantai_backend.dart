import 'dart:typed_data';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:meta/meta.dart';

import 'case_draft.dart';
import 'patient_check.dart';

/// Why a dantAI request did not go through.
enum DantaiFailure {
  /// The add-on is not switched on for this clinic.
  notEnabled,

  /// This account may not dictate for the clinic (not a clinician of it, or
  /// signed out).
  notAllowed,

  /// No connection to the server.
  offline,

  /// The service is busy or over its rate limit; trying again may work.
  busy,

  /// The request was refused as invalid (a clip too long, an empty
  /// transcript).
  rejected,

  /// Anything else.
  failed,
}

/// A dantAI request that did not go through.
class DantaiException implements Exception {
  /// Creates the error.
  const DantaiException(this.kind, [this.message]);

  /// What went wrong.
  final DantaiFailure kind;

  /// Detail for the log; never shown to the user as is.
  final String? message;

  @override
  String toString() =>
      'DantaiException(${kind.name}${message == null ? '' : ': $message'})';
}

/// One clip of the dictation: 16 kHz mono 16-bit audio in a WAV container,
/// at most [maxClipDuration] long.
@immutable
class SpeechClip {
  /// Creates a clip.
  const SpeechClip({
    required this.clinicId,
    required this.sessionId,
    required this.sequence,
    required this.wav,
    required this.duration,
  });

  /// The longest clip the speech service takes in one request.
  static const Duration maxClipDuration = Duration(seconds: 30);

  /// Clinic the dictation belongs to.
  final String clinicId;

  /// The dictation session, for usage metering.
  final String sessionId;

  /// Position of the clip in the session, from 0.
  final int sequence;

  /// WAV bytes.
  final Uint8List wav;

  /// Length of the audio.
  final Duration duration;
}

/// Text of one clip.
@immutable
class Transcription {
  /// Creates a transcription.
  const Transcription({required this.text, this.languageCode});

  /// What was said; empty when nothing was recognised.
  final String text;

  /// Language the service heard (`en-IN`, `hi-IN`), when it says.
  final String? languageCode;
}

/// What the server is told about the patient so the draft and the questions
/// fit: age, sex and what the medical history on file already says. No
/// name, phone number, address or patient number is ever part of it.
@immutable
class PatientContext {
  /// Creates a context.
  const PatientContext({
    this.ageYears,
    this.sex = Sex.unspecified,
    this.historyOnFile = false,
    this.conditions = const [],
    this.allergies = const [],
    this.medications = const [],
  });

  /// Age in whole years, when known.
  final int? ageYears;

  /// Sex as recorded.
  final Sex sex;

  /// Whether a medical history has been recorded for the patient.
  final bool historyOnFile;

  /// History questions answered yes on file, by terminology field key.
  final List<String> conditions;

  /// Allergy substances on file.
  final List<String> allergies;

  /// Medicines on file.
  final List<String> medications;

  /// Under 18.
  bool get isMinor => ageYears != null && ageYears! < 18;

  /// JSON form sent to the server.
  Map<String, Object?> toJson() => {
    'ageYears': ageYears,
    'sex': sex.name,
    'historyOnFile': historyOnFile,
    'conditions': conditions,
    'allergies': allergies,
    'medications': medications,
  };
}

/// Request for a draft: everything dictated so far plus the context. The
/// server keeps no conversation, so each request carries the whole
/// transcript.
@immutable
class DraftRequest {
  /// Creates a request.
  const DraftRequest({
    required this.clinicId,
    required this.sessionId,
    required this.transcript,
    required this.context,
    this.skippedQuestionIds = const [],
    this.drugNames = const [],
  });

  /// Longest transcript a request may carry, in characters.
  static const int maxTranscriptLength = 12000;

  /// Clinic.
  final String clinicId;

  /// The dictation session, for usage metering.
  final String sessionId;

  /// Everything dictated so far, in order.
  final String transcript;

  /// The patient, without identity.
  final PatientContext context;

  /// Questions the dentist skipped; they are not asked again.
  final List<String> skippedQuestionIds;

  /// Generic names in the clinic's drug list, so a dictated drug is written
  /// the way the list spells it.
  final List<String> drugNames;

  /// JSON body sent to the server.
  Map<String, Object?> toJson() => {
    'clinicId': clinicId,
    'sessionId': sessionId,
    'transcript': transcript,
    'context': context.toJson(),
    'skippedQuestionIds': skippedQuestionIds,
    'drugNames': drugNames,
  };
}

/// A draft and the questions still open.
@immutable
class DraftResult {
  /// Creates a result.
  const DraftResult({
    required this.draft,
    this.questions = const [],
    this.spoken = const SpokenIdentity(),
  });

  /// Parses the server's `{draft, questions, spoken}` body. A server from
  /// before the wrong-file check sends no `spoken`.
  factory DraftResult.fromJson(Map<String, Object?> json) {
    final draft = json['draft'];
    final questions = json['questions'];
    final spoken = json['spoken'];
    return DraftResult(
      draft: draft is Map
          ? CaseDraft.fromJson(draft.cast<String, Object?>())
          : const CaseDraft(),
      questions: [
        if (questions is List)
          for (final q in questions)
            if (q is Map) ?DraftQuestion.fromJson(q.cast<String, Object?>()),
      ],
      spoken: spoken is Map
          ? SpokenIdentity.fromJson(spoken.cast<String, Object?>())
          : const SpokenIdentity(),
    );
  }

  /// The draft.
  final CaseDraft draft;

  /// Questions the server asks about gaps in the dictation.
  final List<DraftQuestion> questions;

  /// The patient's name and age as dictated, for the wrong-file check. Not
  /// part of the draft: neither is ever written to the record.
  final SpokenIdentity spoken;
}

/// Where dictation is turned into text and text into a draft. The app's
/// implementation calls two Supabase Edge Functions, which hold the keys of
/// the speech and language services; nothing in the app ever does. Both
/// calls throw [DantaiException].
abstract class DantaiBackend {
  /// Text of one [clip].
  Future<Transcription> transcribe(SpeechClip clip);

  /// A draft of the case file from everything dictated so far.
  Future<DraftResult> draft(DraftRequest request);
}
