import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/history_changes.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:flutter_test/flutter_test.dart';

MedicalHistory _onFile({
  bool diabetes = false,
  num? hba1c,
  String? anticoagulant,
  List<AllergyEntry> allergies = const [],
  List<String> medications = const [],
  String? otherNotes,
}) {
  final t = DateTime.utc(2026, 9, 1);
  return MedicalHistory(
    id: 'mh-1',
    clinicId: 'clinic',
    patientId: 'patient',
    recordedAt: t,
    recordedBy: 'member',
    allergies: allergies,
    medications: medications,
    diabetes: diabetes,
    hba1c: hba1c,
    anticoagulant: anticoagulant,
    otherNotes: otherNotes,
    createdAt: t,
  );
}

void main() {
  test('every dictated history key has a short label', () {
    for (final key in dictatedHistoryKeys) {
      expect(historyKeyLabel(key), isNot(key), reason: key);
    }
  });

  test('a new "yes" is a change; its detail goes where the form keeps it', () {
    const patch = HistoryPatch(
      answers: [
        HistoryAnswer(key: 'diabetes', yes: true, detail: 'HbA1c 7.2'),
        HistoryAnswer(
          key: 'anticoagulants',
          yes: true,
          detail: 'aspirin 75 mg',
        ),
        HistoryAnswer(key: 'cardiac', yes: true, detail: 'stent 2021'),
        HistoryAnswer(key: 'asthma', yes: true, detail: 'uses an inhaler'),
        HistoryAnswer(key: 'thyroid', yes: true),
      ],
    );
    final changes = historyChanges(patch, null);
    expect(
      [for (final c in changes) c.label],
      [
        'Diabetes: yes, HbA1c 7.2',
        'Blood thinner: yes, aspirin 75 mg',
        'Heart condition: yes, stent 2021',
        'Asthma: yes, uses an inhaler',
        'Thyroid disorder: yes',
      ],
    );
    expect(changes.every((c) => !c.removes), isTrue);

    final after = applyHistoryChanges(null, changes);
    expect(after.diabetes, isTrue);
    expect(after.hba1c, '7.2');
    expect(after.anticoagulant, isTrue);
    expect(after.anticoagulantName, 'aspirin 75 mg');
    expect(after.cardiac, isTrue);
    expect(after.cardiacCondition, 'stent 2021');
    expect(after.asthma, isTrue);
    // The form has no field for it, so it is kept in the notes.
    expect(after.otherNotes, 'Asthma: uses an inhaler');
    expect(after.thyroid, isTrue);
  });

  test('a diabetes detail that is not an HbA1c stays in the notes', () {
    final after = applyHistoryChanges(
      null,
      historyChanges(
        const HistoryPatch(
          answers: [
            HistoryAnswer(key: 'diabetes', yes: true, detail: 'on insulin'),
          ],
        ),
        null,
      ),
    );
    expect(after.diabetes, isTrue);
    expect(after.hba1c, '');
    expect(after.otherNotes, 'Diabetes: on insulin');
  });

  test('what the file already says is not a change', () {
    final file = _onFile(
      diabetes: true,
      hba1c: 7.2,
      anticoagulant: 'aspirin 75 mg',
      allergies: const [AllergyEntry(substance: 'Penicillin')],
      medications: const ['Metformin 500 mg'],
    );
    const patch = HistoryPatch(
      answers: [
        HistoryAnswer(key: 'diabetes', yes: true),
        HistoryAnswer(key: 'diabetes', yes: true, detail: 'HbA1c 7.2'),
        HistoryAnswer(
          key: 'anticoagulants',
          yes: true,
          detail: 'aspirin 75 mg',
        ),
        HistoryAnswer(key: 'asthma', yes: false),
      ],
      allergies: [DictatedAllergy(substance: ' penicillin ')],
      medications: ['metformin 500 mg'],
    );
    expect(historyChanges(patch, file), isEmpty);
  });

  test('a changed detail of a recorded condition is a change', () {
    final changes = historyChanges(
      const HistoryPatch(
        answers: [
          HistoryAnswer(key: 'diabetes', yes: true, detail: 'HbA1c 8.1'),
        ],
      ),
      _onFile(diabetes: true, hba1c: 7.2),
    );
    expect(changes.single.label, 'Diabetes: yes, HbA1c 8.1');
    expect(
      applyHistoryChanges(_onFile(diabetes: true, hba1c: 7.2), changes).hba1c,
      '8.1',
    );
  });

  test('"no" where the file says "yes" is a removal, never pre-ticked', () {
    final file = _onFile(diabetes: true, hba1c: 7.2);
    final changes = historyChanges(
      const HistoryPatch(answers: [HistoryAnswer(key: 'diabetes', yes: false)]),
      file,
    );
    expect(changes.single.removes, isTrue);
    expect(changes.single.label, 'Diabetes: on file as yes, dictated as no');
    final after = applyHistoryChanges(file, changes);
    expect(after.diabetes, isFalse);
    expect(after.hba1c, '');
  });

  test('"no" with nothing on file changes nothing', () {
    expect(
      historyChanges(
        const HistoryPatch(
          answers: [
            HistoryAnswer(key: 'diabetes', yes: false),
            HistoryAnswer(key: 'pregnancy', yes: false),
          ],
          noKnownAllergies: true,
        ),
        null,
      ),
      isEmpty,
    );
  });

  test('new allergies are added with their prescribing group', () {
    final file = _onFile(allergies: const [AllergyEntry(substance: 'Sulfa')]);
    final changes = historyChanges(
      const HistoryPatch(
        allergies: [
          DictatedAllergy(substance: 'Penicillin', reaction: 'rash'),
          DictatedAllergy(substance: 'sulfa'),
          DictatedAllergy(substance: 'Brufen'),
          DictatedAllergy(substance: 'PENICILLIN'),
        ],
      ),
      file,
    );
    expect(
      [for (final c in changes) c.label],
      ['Allergy: Penicillin (rash)', 'Allergy: Brufen'],
    );
    final after = applyHistoryChanges(file, changes);
    expect(
      [for (final a in after.allergies) a.substance],
      ['Sulfa', 'Penicillin', 'Brufen'],
    );
    expect(after.allergies[1].allergyGroup, AllergyGroups.penicillin);
    expect(after.allergies[1].reaction, 'rash');
    expect(after.allergies[2].allergyGroup, AllergyGroups.nsaid);
  });

  test('new medicines are added once', () {
    final file = _onFile(medications: const ['Metformin 500 mg']);
    final changes = historyChanges(
      const HistoryPatch(
        medications: ['Amlodipine 5 mg', 'METFORMIN 500 MG', 'Amlodipine 5 mg'],
      ),
      file,
    );
    expect(changes.single.label, 'Medicine: Amlodipine 5 mg');
    expect(applyHistoryChanges(file, changes).medications, [
      'Metformin 500 mg',
      'Amlodipine 5 mg',
    ]);
  });

  test('only ticked changes are applied', () {
    final changes = historyChanges(
      const HistoryPatch(
        answers: [
          HistoryAnswer(key: 'diabetes', yes: true),
          HistoryAnswer(key: 'hypertension', yes: true),
        ],
      ),
      null,
    );
    final after = applyHistoryChanges(null, [changes[1]]);
    expect(after.diabetes, isFalse);
    expect(after.hypertension, isTrue);
  });

  test(
    '"no allergies" against recorded allergies warns and changes nothing',
    () {
      final file = _onFile(
        allergies: const [AllergyEntry(substance: 'Penicillin')],
      );
      const patch = HistoryPatch(noKnownAllergies: true);
      expect(historyChanges(patch, file), isEmpty);
      expect(historyWarnings(patch, file).single, contains('Penicillin'));
      expect(historyWarnings(patch, null), isEmpty);
      expect(historyWarnings(const HistoryPatch(), file), isEmpty);
    },
  );
}
