import 'package:ampdent_core/ampdent_core.dart';

import 'case_draft.dart';
import 'dantai_backend.dart';

/// Ids of the questions the app itself insists on. The server is told to
/// use the same ids when it asks about the same gap, so a question is shown
/// once.
abstract final class QuestionIds {
  /// No chief complaint was dictated.
  static const String chiefComplaint = 'chiefComplaint';

  /// Drugs were dictated and nothing is known about allergies.
  static const String allergies = 'allergies';

  /// Drugs were dictated for a woman of child-bearing age and nothing is
  /// known about pregnancy.
  static const String pregnancy = 'pregnancy';

  /// A dictated drug has no dose, frequency or number of days.
  static String rxLine(String drug) => 'rx:${drug.trim().toLowerCase()}';
}

/// Most questions shown at once: a dentist between patients answers a few,
/// not a form.
const int maxOpenQuestions = 4;

/// Youngest and oldest age at which pregnancy is asked about before drugs.
const int _pregnancyAgeFrom = 15;
const int _pregnancyAgeTo = 50;

/// Questions the app asks whatever the server returned, because a saved
/// record or a prescription depends on them: the chief complaint, allergies
/// and pregnancy before any drug, and the missing parts of a dictated drug.
/// They are worked out on the phone so they never depend on the language
/// model. [skipped] ids are left out.
List<DraftQuestion> requiredQuestions({
  required CaseDraft draft,
  required PatientContext context,
  Set<String> skipped = const {},
}) {
  final out = <DraftQuestion>[];
  void ask(String id, String text) {
    if (!skipped.contains(id)) out.add(DraftQuestion(id: id, text: text));
  }

  if (!draft.note.containsKey('chiefComplaint')) {
    ask(QuestionIds.chiefComplaint, 'What is the chief complaint?');
  }
  if (draft.prescription.isNotEmpty) {
    final history = draft.history;
    final allergiesKnown =
        context.historyOnFile ||
        history.allergies.isNotEmpty ||
        history.noKnownAllergies;
    if (!allergiesKnown) {
      ask(QuestionIds.allergies, 'Any drug allergies?');
    }
    final age = context.ageYears;
    final pregnancyKnown =
        context.historyOnFile || history.answerTo('pregnancy') != null;
    if (context.sex == Sex.female &&
        age != null &&
        age >= _pregnancyAgeFrom &&
        age <= _pregnancyAgeTo &&
        !pregnancyKnown) {
      ask(QuestionIds.pregnancy, 'Is the patient pregnant or breastfeeding?');
    }
    for (final line in draft.prescription) {
      final missing = line.missingParts;
      if (missing.isEmpty) continue;
      ask(QuestionIds.rxLine(line.drug), '${line.drug}: ${_join(missing)}?');
    }
  }
  return out;
}

/// The questions to show: the app's [own] first, then the
/// server's, without repeats or skipped ones, at most [maxOpenQuestions].
List<DraftQuestion> openQuestions({
  required List<DraftQuestion> own,
  required List<DraftQuestion> fromServer,
  Set<String> skipped = const {},
}) {
  final seen = <String>{};
  final out = <DraftQuestion>[];
  for (final q in [...own, ...fromServer]) {
    if (skipped.contains(q.id) || !seen.add(q.id)) continue;
    out.add(q);
    if (out.length == maxOpenQuestions) break;
  }
  return out;
}

String _join(List<String> parts) => switch (parts.length) {
  1 => parts.single,
  2 => '${parts[0]} and ${parts[1]}',
  _ =>
    '${parts.sublist(0, parts.length - 1).join(', ')} and '
        '${parts.last}',
};
