import 'package:ampdent_core/ampdent_core.dart';
import 'package:meta/meta.dart';

import 'dictated_finding.dart';
import 'next_visit.dart';

/// Case-sheet sections a dictation may fill, by terminology section key
/// (`caseSheetSections`), in case-sheet order. The medical history has its
/// own structured part ([HistoryPatch]) and is not a note section here.
const List<String> dictatedNoteSectionKeys = [
  'chiefComplaint',
  'historyOfPresentIllness',
  'pastDentalHistory',
  'personalHistory',
  'extraoralExamination',
  'intraoralExamination',
  'provisionalDiagnosis',
  'investigations',
  'finalDiagnosis',
  'treatmentPlan',
  'treatmentDone',
  'advice',
  'followUp',
];

/// Medical-history questions a dictation may answer yes or no, by
/// terminology field key (`medicalHistoryFieldKeys`). Allergies are carried
/// as entries ([HistoryPatch.allergies]), not as an answer.
const List<String> dictatedHistoryKeys = [
  'diabetes',
  'hypertension',
  'cardiac',
  'bleedingDisorder',
  'anticoagulants',
  'antiresorptives',
  'pregnancy',
  'asthma',
  'epilepsy',
  'thyroid',
  'steroids',
  'hepatitis',
  'hiv',
  'smoking',
  'alcohol',
];

String? _text(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

List<Map<String, Object?>> _maps(Object? value) => [
  if (value is List)
    for (final item in value)
      if (item is Map) item.cast<String, Object?>(),
];

/// One yes/no answer to a medical-history question, as dictated.
@immutable
class HistoryAnswer {
  /// Creates an answer.
  const HistoryAnswer({required this.key, required this.yes, this.detail});

  /// Parses an answer; null when the key is not one of
  /// [dictatedHistoryKeys] or the value is not a boolean.
  static HistoryAnswer? fromJson(Map<String, Object?> json) {
    final key = json['key'];
    final yes = json['yes'];
    if (key is! String || !dictatedHistoryKeys.contains(key) || yes is! bool) {
      return null;
    }
    return HistoryAnswer(key: key, yes: yes, detail: _text(json['detail']));
  }

  /// Terminology field key (`diabetes`, `anticoagulants`).
  final String key;

  /// Whether the dentist said the patient has it.
  final bool yes;

  /// What was said about it (`HbA1c 7.2`, `aspirin 75 mg`).
  final String? detail;

  /// JSON form.
  Map<String, Object?> toJson() => {'key': key, 'yes': yes, 'detail': detail};
}

/// An allergy as dictated.
@immutable
class DictatedAllergy {
  /// Creates an allergy.
  const DictatedAllergy({required this.substance, this.reaction});

  /// Parses an allergy; null without a substance.
  static DictatedAllergy? fromJson(Map<String, Object?> json) {
    final substance = _text(json['substance']);
    if (substance == null) return null;
    return DictatedAllergy(
      substance: substance,
      reaction: _text(json['reaction']),
    );
  }

  /// Substance (`Penicillin`).
  final String substance;

  /// Reaction, when said (`rash`).
  final String? reaction;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'substance': substance,
    'reaction': reaction,
  };
}

/// What a dictation says about the medical history: only what was said,
/// never a full history. The app shows it against the history on file.
@immutable
class HistoryPatch {
  /// Creates a patch.
  const HistoryPatch({
    this.answers = const [],
    this.allergies = const [],
    this.noKnownAllergies = false,
    this.medications = const [],
  });

  /// Parses a patch, dropping entries it does not understand. Only the last
  /// answer to a question is kept.
  factory HistoryPatch.fromJson(Map<String, Object?> json) {
    final answers = <String, HistoryAnswer>{};
    for (final item in _maps(json['answers'])) {
      final answer = HistoryAnswer.fromJson(item);
      if (answer != null) answers[answer.key] = answer;
    }
    final allergies = [
      for (final item in _maps(json['allergies']))
        ?DictatedAllergy.fromJson(item),
    ];
    return HistoryPatch(
      answers: answers.values.toList(),
      allergies: allergies,
      noKnownAllergies: json['noKnownAllergies'] == true && allergies.isEmpty,
      medications: [
        if (json['medications'] is List)
          for (final item in json['medications']! as List) ?_text(item),
      ],
    );
  }

  /// Yes/no answers, one per question at most.
  final List<HistoryAnswer> answers;

  /// Allergies named in the dictation.
  final List<DictatedAllergy> allergies;

  /// The dentist said the patient has no allergies.
  final bool noKnownAllergies;

  /// Medicines the patient is on, as said.
  final List<String> medications;

  /// Whether the dictation said nothing about the history.
  bool get isEmpty =>
      answers.isEmpty &&
      allergies.isEmpty &&
      !noKnownAllergies &&
      medications.isEmpty;

  /// The answer to [key], or null when the dictation did not cover it.
  HistoryAnswer? answerTo(String key) {
    for (final a in answers) {
      if (a.key == key) return a;
    }
    return null;
  }

  /// JSON form.
  Map<String, Object?> toJson() => {
    'answers': [for (final a in answers) a.toJson()],
    'allergies': [for (final a in allergies) a.toJson()],
    'noKnownAllergies': noKnownAllergies,
    'medications': medications,
  };
}

/// Longest course a dictated line may carry; a longer one is treated as
/// misheard and left for the dentist to enter.
const int maxDictatedDurationDays = 90;

/// One prescription line as dictated. Every part except the drug may be
/// missing; nothing here is taken from the drug list.
@immutable
class DictatedRxLine {
  /// Creates a line.
  const DictatedRxLine({
    required this.drug,
    this.strength,
    this.form,
    this.dose,
    this.frequency,
    this.durationDays,
    this.instructions,
  });

  /// Parses a line; null without a drug name. A duration outside
  /// 1..[maxDictatedDurationDays] is dropped.
  static DictatedRxLine? fromJson(Map<String, Object?> json) {
    final drug = _text(json['drug']);
    if (drug == null) return null;
    final days = json['durationDays'];
    return DictatedRxLine(
      drug: drug,
      strength: _text(json['strength']),
      form: _text(json['form']),
      dose: _text(json['dose']),
      frequency: _text(json['frequency']),
      durationDays: days is int && days >= 1 && days <= maxDictatedDurationDays
          ? days
          : null,
      instructions: _text(json['instructions']),
    );
  }

  /// Drug as said (generic or brand).
  final String drug;

  /// Strength as said (`500 mg`).
  final String? strength;

  /// Form as said (`tablet`).
  final String? form;

  /// Dose as said (`1 tablet`).
  final String? dose;

  /// Frequency as said, in the prescription's notation (`1-0-1`, `SOS`).
  final String? frequency;

  /// Days.
  final int? durationDays;

  /// Instructions (`after food`).
  final String? instructions;

  /// Parts the dentist did not say, in the order they are asked for.
  List<String> get missingParts => [
    if (dose == null) 'dose',
    if (frequency == null) 'frequency',
    if (durationDays == null) 'days',
  ];

  /// JSON form.
  Map<String, Object?> toJson() => {
    'drug': drug,
    'strength': strength,
    'form': form,
    'dose': dose,
    'frequency': frequency,
    'durationDays': durationDays,
    'instructions': instructions,
  };
}

/// A question dantAI shows the dentist. Shown only, never spoken.
@immutable
class DraftQuestion {
  /// Creates a question.
  const DraftQuestion({required this.id, required this.text});

  /// Parses a question; null without an id or text.
  static DraftQuestion? fromJson(Map<String, Object?> json) {
    final id = _text(json['id']);
    final text = _text(json['text']);
    if (id == null || text == null) return null;
    return DraftQuestion(id: id, text: text);
  }

  /// Stable id of the gap it asks about (`chiefComplaint`, `allergies`), so
  /// a skipped question is not asked again.
  final String id;

  /// The question.
  final String text;

  /// JSON form.
  Map<String, Object?> toJson() => {'id': id, 'text': text};
}

/// The draft a dictation was turned into: case-sheet text, what was said
/// about the medical history, prescription lines, and findings for the
/// tooth chart. It lives outside the clinical tables; the dentist edits and
/// approves it before anything is saved.
@immutable
class CaseDraft {
  /// Creates a draft.
  const CaseDraft({
    this.note = const {},
    this.history = const HistoryPatch(),
    this.prescription = const [],
    this.findings = const [],
    this.nextVisit,
  });

  /// Parses a draft, keeping only what this build understands: note
  /// sections in [dictatedNoteSectionKeys] with text, history answers in
  /// [dictatedHistoryKeys], prescription lines that name a drug, and
  /// findings of a [DictatedFindingKind] on an FDI tooth (one per tooth and
  /// kind, the later one; a server from before the tooth chart sends none).
  factory CaseDraft.fromJson(Map<String, Object?> json) {
    final rawNote = json['note'];
    final note = <String, String>{};
    if (rawNote is Map) {
      for (final key in dictatedNoteSectionKeys) {
        final text = _text(rawNote[key]);
        if (text != null) note[key] = text;
      }
    }
    final rawHistory = json['history'];
    final findings = <(ToothId, DictatedFindingKind), DictatedFinding>{};
    for (final item in _maps(json['findings'])) {
      final finding = DictatedFinding.fromJson(item);
      if (finding == null) continue;
      // A correction takes the earlier entry's place, at the end.
      final key = (finding.tooth, finding.kind);
      findings.remove(key);
      findings[key] = finding;
    }
    return CaseDraft(
      note: note,
      history: rawHistory is Map
          ? HistoryPatch.fromJson(rawHistory.cast<String, Object?>())
          : const HistoryPatch(),
      prescription: [
        for (final item in _maps(json['prescription']))
          ?DictatedRxLine.fromJson(item),
      ],
      findings: findings.values.take(maxDictatedFindings).toList(),
      nextVisit: DictatedNextVisit.fromJson(json['nextVisit']),
    );
  }

  /// Case-sheet text by section key; a section that was not dictated is
  /// absent.
  final Map<String, String> note;

  /// What the dictation says about the medical history.
  final HistoryPatch history;

  /// Prescription lines as dictated.
  final List<DictatedRxLine> prescription;

  /// Findings the dentist stated for a tooth, for the tooth chart.
  final List<DictatedFinding> findings;

  /// When the dentist said the patient should come back, if they said it.
  /// It is not for the case file and is never saved with it: it travels
  /// with the draft so that the review page can offer the booking form.
  final DictatedNextVisit? nextVisit;

  /// Whether the dictation produced nothing to review.
  bool get isEmpty =>
      note.isEmpty &&
      history.isEmpty &&
      prescription.isEmpty &&
      findings.isEmpty;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'note': note,
    'history': history.toJson(),
    'prescription': [for (final l in prescription) l.toJson()],
    'findings': [for (final f in findings) f.toJson()],
    'nextVisit': nextVisit?.toJson(),
  };
}
