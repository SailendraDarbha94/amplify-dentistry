/// An unapproved dictation as it is kept on the phone between launches, so
/// that Android closing the app in the background loses none of it. It is
/// still not a record: nothing of it is in the clinical tables, and it goes
/// when the dentist approves or discards it, or after [KeptDictation.maxAge].
/// The audio is never kept; only what was already turned into text.
library;

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:flutter/foundation.dart';

/// What the dentist changed on the review page. It is kept with the
/// dictation, so "Dictate more", leaving the page or the app closing loses
/// no correction.
@immutable
class ReviewEdits {
  /// Creates the edits.
  const ReviewEdits({
    this.text = const {},
    this.editedFrom = const {},
    this.untickedSections = const {},
    this.historyTicks = const {},
    this.untickedRx = const {},
    this.findingTeeth = const {},
    this.findingTicks = const {},
    this.untickedVisit,
  });

  /// Parses the stored form; anything malformed is dropped.
  factory ReviewEdits.fromJson(Object? json) {
    if (json is! Map) return const ReviewEdits();
    Map<String, String> texts(Object? value) => {
      if (value is Map)
        for (final MapEntry(:key, :value) in value.entries)
          if (key is String && value is String) key: value,
    };
    Set<String> names(Object? value) => {
      if (value is List)
        for (final item in value)
          if (item is String) item,
    };
    Map<String, bool> ticks(Object? value) => {
      if (value is Map)
        for (final MapEntry(:key, :value) in value.entries)
          if (key is String && value is bool) key: value,
    };
    final visit = json['untickedVisit'];
    return ReviewEdits(
      text: texts(json['text']),
      editedFrom: texts(json['editedFrom']),
      untickedSections: names(json['untickedSections']),
      historyTicks: ticks(json['historyTicks']),
      untickedRx: names(json['untickedRx']),
      findingTeeth: texts(json['findingTeeth']),
      findingTicks: ticks(json['findingTicks']),
      untickedVisit: visit is String ? visit : null,
    );
  }

  /// Text of the case-sheet sections the dentist changed, by section key.
  final Map<String, String> text;

  /// The draft's text each changed section was edited from. A later draft
  /// that says something else there is offered beside the correction, never
  /// put in its place.
  final Map<String, String> editedFrom;

  /// Sections the dentist unticked.
  final Set<String> untickedSections;

  /// Medical-history changes whose tick the dentist set, by change id.
  final Map<String, bool> historyTicks;

  /// Prescription lines the dentist unticked, by [rxKey].
  final Set<String> untickedRx;

  /// Findings for the tooth chart whose tooth the dentist corrected: the
  /// FDI number they were moved to, by [findingKey].
  final Map<String, String> findingTeeth;

  /// Findings whose tick the dentist set, by [findingKey].
  final Map<String, bool> findingTicks;

  /// The next visit the dentist unticked, as [visitKey] names it. Another
  /// one dictated later is offered again.
  final String? untickedVisit;

  /// Whether nothing was changed.
  bool get isEmpty =>
      text.isEmpty &&
      untickedSections.isEmpty &&
      historyTicks.isEmpty &&
      untickedRx.isEmpty &&
      findingTeeth.isEmpty &&
      findingTicks.isEmpty &&
      untickedVisit == null;

  /// How a dictated prescription line is told from the others: its place
  /// in the list can change when more is dictated.
  static String rxKey(DictatedRxLine line) =>
      '${line.drug}|${line.strength ?? ''}'.toLowerCase();

  /// How a dictated finding is told from the others: a draft holds one per
  /// tooth and kind, and its words may change when more is dictated.
  static String findingKey(DictatedFinding finding) =>
      '${finding.tooth.storageKey}|${finding.kind.name}';

  /// How a dictated next visit is told from another: by when it is.
  static String visitKey(DictatedNextVisit visit) => [
    visit.count,
    visit.unit?.name,
    visit.weekday,
    visit.day,
    visit.month,
  ].map((part) => part ?? '').join('|');

  /// Stored form.
  Map<String, Object?> toJson() => {
    'text': text,
    'editedFrom': editedFrom,
    'untickedSections': untickedSections.toList()..sort(),
    'historyTicks': historyTicks,
    'untickedRx': untickedRx.toList()..sort(),
    'findingTeeth': findingTeeth,
    'findingTicks': findingTicks,
    'untickedVisit': untickedVisit,
  };

  @override
  bool operator ==(Object other) =>
      other is ReviewEdits &&
      mapEquals(other.text, text) &&
      mapEquals(other.editedFrom, editedFrom) &&
      setEquals(other.untickedSections, untickedSections) &&
      mapEquals(other.historyTicks, historyTicks) &&
      setEquals(other.untickedRx, untickedRx) &&
      mapEquals(other.findingTeeth, findingTeeth) &&
      mapEquals(other.findingTicks, findingTicks) &&
      other.untickedVisit == untickedVisit;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(text.entries.map((e) => (e.key, e.value))),
    Object.hashAllUnordered(untickedSections),
    Object.hashAllUnordered(historyTicks.keys),
    Object.hashAllUnordered(untickedRx),
    Object.hashAllUnordered(findingTeeth.keys),
    Object.hashAllUnordered(findingTicks.keys),
    untickedVisit,
  );
}

/// One unapproved dictation, as stored.
@immutable
class KeptDictation {
  /// Creates the value.
  const KeptDictation({
    required this.patientId,
    required this.sessionId,
    required this.sequence,
    required this.dictatedAt,
    this.transcript = const [],
    this.draft = const CaseDraft(),
    this.spoken = const SpokenIdentity(),
    this.serverQuestions = const [],
    this.skipped = const {},
    this.hasDraft = false,
    this.draftedClips = 0,
    this.speech = Duration.zero,
    this.drafts = 0,
    this.unsent = Duration.zero,
    this.review = const ReviewEdits(),
  });

  /// Version of the stored layout; a file of another version is not read.
  static const int version = 1;

  /// How long an unapproved dictation waits. One nobody came back to is
  /// removed, so that what was said about a patient does not stay on the
  /// phone for good.
  static const Duration maxAge = Duration(days: 7);

  /// Parses the stored form; null when it is not a dictation this build
  /// understands.
  static KeptDictation? fromJson(Object? json) {
    if (json is! Map || json['version'] != version) return null;
    final patientId = json['patientId'];
    final sessionId = json['sessionId'];
    final sequence = json['sequence'];
    final dictatedAt = json['dictatedAt'];
    if (patientId is! String? ||
        sessionId is! String ||
        sessionId.isEmpty ||
        sequence is! int ||
        dictatedAt is! String) {
      return null;
    }
    final at = DateTime.tryParse(dictatedAt);
    if (at == null) return null;
    int count(String key) => switch (json[key]) {
      final int n when n >= 0 => n,
      _ => 0,
    };
    final transcript = json['transcript'];
    final draft = json['draft'];
    final spoken = json['spoken'];
    final questions = json['serverQuestions'];
    final skipped = json['skipped'];
    final heard = [
      if (transcript is List)
        for (final text in transcript)
          if (text is String && text.isNotEmpty) text,
    ];
    return KeptDictation(
      patientId: patientId,
      sessionId: sessionId,
      sequence: sequence < 0 ? 0 : sequence,
      dictatedAt: at.toUtc(),
      transcript: heard,
      draft: draft is Map
          ? CaseDraft.fromJson(draft.cast<String, Object?>())
          : const CaseDraft(),
      spoken: spoken is Map
          ? SpokenIdentity.fromJson(spoken.cast<String, Object?>())
          : const SpokenIdentity(),
      serverQuestions: [
        if (questions is List)
          for (final q in questions)
            if (q is Map) ?DraftQuestion.fromJson(q.cast<String, Object?>()),
      ],
      skipped: {
        if (skipped is List)
          for (final id in skipped)
            if (id is String) id,
      },
      hasDraft: json['hasDraft'] == true,
      draftedClips: count('draftedClips').clamp(0, heard.length),
      speech: Duration(milliseconds: count('speechMs')),
      drafts: count('drafts'),
      unsent: Duration(milliseconds: count('unsentMs')),
      review: ReviewEdits.fromJson(json['review']),
    );
  }

  /// The patient it is about; null for a dictation started from the home
  /// screen whose file has not been chosen yet.
  final String? patientId;

  /// Id of the dictation on the usage meter; a dictation read back stays
  /// the same dictation there.
  final String sessionId;

  /// Number of the next clip.
  final int sequence;

  /// When speech was last added (UTC).
  final DateTime dictatedAt;

  /// Text of each clip, in order.
  final List<String> transcript;

  /// The latest draft.
  final CaseDraft draft;

  /// The patient's name and age as dictated, for the wrong-file check.
  final SpokenIdentity spoken;

  /// The questions the server asked with the latest draft.
  final List<DraftQuestion> serverQuestions;

  /// Questions the dentist skipped.
  final Set<String> skipped;

  /// Whether a draft has been written.
  final bool hasDraft;

  /// How many clips of [transcript] the latest draft was written from.
  final int draftedClips;

  /// Speech sent for recognition so far.
  final Duration speech;

  /// Drafts written so far.
  final int drafts;

  /// Speech that was heard but had not been turned into text when this was
  /// stored (no connection). The audio is not kept, so it is lost if the
  /// app closes; the dentist is told how much.
  final Duration unsent;

  /// What the dentist changed on the review page.
  final ReviewEdits review;

  /// Whether there is nothing worth keeping.
  bool get isEmpty =>
      transcript.isEmpty && !hasDraft && unsent == Duration.zero;

  /// Whether it has waited longer than [maxAge] at [now].
  bool isExpired(DateTime now) => now.toUtc().difference(dictatedAt) > maxAge;

  /// Stored form.
  Map<String, Object?> toJson() => {
    'version': version,
    'patientId': patientId,
    'sessionId': sessionId,
    'sequence': sequence,
    'dictatedAt': dictatedAt.toUtc().toIso8601String(),
    'transcript': transcript,
    'draft': draft.toJson(),
    'spoken': spoken.toJson(),
    'serverQuestions': [for (final q in serverQuestions) q.toJson()],
    'skipped': skipped.toList()..sort(),
    'hasDraft': hasDraft,
    'draftedClips': draftedClips,
    'speechMs': speech.inMilliseconds,
    'drafts': drafts,
    'unsentMs': unsent.inMilliseconds,
    'review': review.toJson(),
  };
}
