import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/notes/medical_history_model.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:flutter/foundation.dart';

/// Short name of a medical-history question, for the review page.
String historyKeyLabel(String key) => switch (key) {
  'diabetes' => 'Diabetes',
  'hypertension' => 'High blood pressure',
  'cardiac' => 'Heart condition',
  'bleedingDisorder' => 'Bleeding disorder',
  'anticoagulants' => 'Blood thinner',
  'antiresorptives' => 'Bisphosphonate or denosumab',
  'pregnancy' => 'Pregnant',
  'asthma' => 'Asthma',
  'epilepsy' => 'Epilepsy',
  'thyroid' => 'Thyroid disorder',
  'steroids' => 'Steroids',
  'hepatitis' => 'Hepatitis B or C',
  'hiv' => 'HIV or low immunity',
  'smoking' => 'Tobacco',
  'alcohol' => 'Alcohol',
  _ => key,
};

/// One difference between the dictation and the medical history on file,
/// which the dentist ticks or unticks before approving.
@immutable
class HistoryChange {
  /// Creates a change.
  const HistoryChange({
    required this.id,
    required this.label,
    required this.apply,
    this.removes = false,
  });

  /// Stable id (`answer:diabetes`, `allergy:penicillin`).
  final String id;

  /// What the review page shows (`Diabetes: yes, HbA1c 7.2`).
  final String label;

  /// Writes the change into a history draft.
  final MedicalHistoryDraft Function(MedicalHistoryDraft) apply;

  /// The dictation says "no" where the file says "yes". Never ticked by
  /// default: a misheard "no" must not clear a recorded condition.
  final bool removes;
}

String _fold(String text) => normaliseAllergySubstance(text);

/// The HbA1c value in [detail] (`HbA1c 7.2` -> `7.2`), or null when it
/// names none. The digit inside "HbA1c" itself is not a value.
String? _hba1c(String detail) => RegExp(
  r'hba1c\D*(\d+(\.\d+)?)',
  caseSensitive: false,
).firstMatch(detail)?.group(1);

/// Adds a line to the free-text notes unless it is already there.
MedicalHistoryDraft _withNote(MedicalHistoryDraft draft, String line) {
  final current = draft.otherNotes.trim();
  if (_fold(current).contains(_fold(line))) return draft;
  return draft.copyWith(otherNotes: current.isEmpty ? line : '$current\n$line');
}

/// Applies a "yes" with what was said about it. A detail goes into the
/// field the history form has for that question; where the form has none
/// it is kept in the notes, never dropped.
MedicalHistoryDraft _applyYes(MedicalHistoryDraft draft, HistoryAnswer a) {
  final yes = draft.answer(a.key, true);
  final detail = a.detail;
  if (detail == null) return yes;
  return switch (a.key) {
    'diabetes' => switch (_hba1c(detail)) {
      final value? => yes.copyWith(hba1c: value),
      _ => _withNote(yes, 'Diabetes: $detail'),
    },
    'cardiac' => yes.copyWith(cardiacCondition: detail),
    'anticoagulants' => yes.copyWith(anticoagulantName: detail),
    'antiresorptives' => yes.copyWith(antiresorptiveName: detail),
    _ => _withNote(yes, '${historyKeyLabel(a.key)}: $detail'),
  };
}

/// Whether the file already says what [a] says, detail included.
bool _alreadyOnFile(MedicalHistoryDraft onFile, HistoryAnswer a) {
  if (onFile.isYes(a.key) != a.yes) return false;
  if (!a.yes || a.detail == null) return true;
  final after = _applyYes(onFile, a);
  return after.hba1c == onFile.hba1c &&
      after.cardiacCondition == onFile.cardiacCondition &&
      after.anticoagulantName == onFile.anticoagulantName &&
      after.antiresorptiveName == onFile.antiresorptiveName &&
      after.otherNotes == onFile.otherNotes;
}

/// What the dictation would change in the medical history on file
/// ([onFile], null when none has been recorded): new or changed "yes"
/// answers, "no" where the file says "yes" ([HistoryChange.removes]), new
/// allergies and new medicines. A "no" where nothing is recorded changes
/// nothing and is not listed.
List<HistoryChange> historyChanges(HistoryPatch patch, MedicalHistory? onFile) {
  final base = MedicalHistoryDraft.fromHistory(onFile);
  final changes = <HistoryChange>[];
  for (final a in patch.answers) {
    if (_alreadyOnFile(base, a)) continue;
    final label = historyKeyLabel(a.key);
    if (a.yes) {
      changes.add(
        HistoryChange(
          id: 'answer:${a.key}',
          label: a.detail == null ? '$label: yes' : '$label: yes, ${a.detail}',
          apply: (draft) => _applyYes(draft, a),
        ),
      );
    } else {
      changes.add(
        HistoryChange(
          id: 'answer:${a.key}',
          label: '$label: on file as yes, dictated as no',
          removes: true,
          apply: (draft) => draft.answer(a.key, false),
        ),
      );
    }
  }
  final known = {for (final a in base.allergies) _fold(a.substance)};
  for (final a in patch.allergies) {
    final key = _fold(a.substance);
    if (key.isEmpty || !known.add(key)) continue;
    changes.add(
      HistoryChange(
        id: 'allergy:$key',
        label: a.reaction == null
            ? 'Allergy: ${a.substance}'
            : 'Allergy: ${a.substance} (${a.reaction})',
        apply: (draft) => draft.copyWith(
          allergies: [
            ...draft.allergies,
            AllergyEntry(
              substance: a.substance,
              reaction: a.reaction,
              allergyGroup: inferAllergyGroup(a.substance),
            ),
          ],
        ),
      ),
    );
  }
  final taking = {for (final m in base.medications) m.trim().toLowerCase()};
  for (final medication in patch.medications) {
    final key = medication.trim().toLowerCase();
    if (key.isEmpty || !taking.add(key)) continue;
    changes.add(
      HistoryChange(
        id: 'medication:$key',
        label: 'Medicine: $medication',
        apply: (draft) =>
            draft.copyWith(medications: [...draft.medications, medication]),
      ),
    );
  }
  return changes;
}

/// Things the dentist should see that the review does not change: the
/// dictation says "no allergies" while allergies are on file.
List<String> historyWarnings(HistoryPatch patch, MedicalHistory? onFile) {
  final recorded = onFile?.allergies ?? const <AllergyEntry>[];
  return [
    if (patch.noKnownAllergies && recorded.isNotEmpty)
      'Dictated as no allergies, but on file: '
          '${recorded.map((a) => a.substance).join(', ')}. '
          'The file is not changed; edit the medical history if it is wrong.',
  ];
}

/// The history on file with the ticked [changes] applied.
MedicalHistoryDraft applyHistoryChanges(
  MedicalHistory? onFile,
  Iterable<HistoryChange> changes,
) => changes.fold(
  MedicalHistoryDraft.fromHistory(onFile),
  (draft, change) => change.apply(draft),
);
