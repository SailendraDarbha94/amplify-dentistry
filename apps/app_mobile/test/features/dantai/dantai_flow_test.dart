import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dantai_session.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:ampdent_mobile/features/prescriptions/rx_line_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dantai_test_env.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

/// The patient's notes (through the visit: a stream's first value never
/// arrives inside a widget test's fake clock).
Future<List<ClinicalNote>> _notes(DantaiTestEnv env) async {
  final visit = await env.repos.appointments.openVisit(testPatientId);
  if (visit == null) return const [];
  return env.repos.clinical.notesForVisit(visit.id);
}

/// Scrolls the page until [finder] is built and on screen.
Future<void> _see(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
}

/// Dictates one sentence: microphone on, speak, microphone off.
Future<void> _dictate(WidgetTester tester, DantaiTestEnv env) async {
  await _tap(tester, 'dantai-mic');
  expect(find.text(DantaiStrings.listening), findsOneWidget);
  env.microphone.speak(sentence());
  await settle(tester);
  await _tap(tester, 'dantai-mic');
}

const _firstDraft = DraftResult(
  draft: CaseDraft(
    note: {
      'chiefComplaint': 'Pain in lower left back tooth for 3 days',
      'provisionalDiagnosis': 'Irreversible pulpitis',
    },
    prescription: [
      DictatedRxLine(drug: 'Amoxicillin', strength: '500 mg'),
      DictatedRxLine(
        drug: 'Ibuprofen',
        strength: '400 mg',
        dose: '1 tablet',
        frequency: '1-0-1',
        durationDays: 3,
        instructions: 'after food',
      ),
    ],
  ),
  questions: [DraftQuestion(id: 'tooth', text: 'Which tooth is it?')],
);

const _secondDraft = DraftResult(
  draft: CaseDraft(
    note: {
      'chiefComplaint': 'Pain in 36 for 3 days',
      'provisionalDiagnosis': 'Irreversible pulpitis 36',
      'treatmentPlan': 'RCT 36',
    },
    history: HistoryPatch(
      answers: [
        HistoryAnswer(key: 'diabetes', yes: true, detail: 'HbA1c 7.2'),
        HistoryAnswer(key: 'pregnancy', yes: false),
      ],
      allergies: [DictatedAllergy(substance: 'Penicillin', reaction: 'rash')],
    ),
    prescription: [
      DictatedRxLine(
        drug: 'Amoxicillin',
        strength: '500 mg',
        dose: '1 capsule',
        frequency: '1-1-1',
        durationDays: 5,
      ),
      DictatedRxLine(
        drug: 'Ibuprofen',
        strength: '400 mg',
        dose: '1 tablet',
        frequency: '1-0-1',
        durationDays: 3,
        instructions: 'after food',
      ),
    ],
  ),
);

void main() {
  testWidgets('dictate, answer, review, approve, prescribe', (tester) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.addAll([
      'pain lower left back tooth three days pulpitis amoxicillin 500 ibuprofen',
      'tooth 36 diabetic hba1c 7.2 allergic to penicillin not pregnant',
    ]);
    env.backend.drafts.addAll([_firstDraft, _secondDraft]);
    await env.pumpApp(tester);

    // The patient page has the dantAI button.
    await _tap(tester, 'qa-dantai');
    expect(env.location, '/patients/$testPatientId/dantai');
    expect(find.text(DantaiStrings.intro), findsOneWidget);
    expect(_key('dantai-review'), findsNothing);

    // First dictation: what was heard, the draft and the questions appear.
    await _dictate(tester, env);
    expect(find.text(DantaiStrings.tapToDictate), findsOneWidget);
    expect(find.text('Note: 2 sections'), findsOneWidget);
    expect(find.text('Prescription: 2 drugs'), findsOneWidget);
    // The app's safety questions come first; the server's after them.
    expect(_key('dantai-question-allergies'), findsOneWidget);
    expect(_key('dantai-question-pregnancy'), findsOneWidget);
    expect(_key('dantai-question-rx:amoxicillin'), findsOneWidget);
    expect(find.text('Amoxicillin: dose, frequency and days?'), findsOneWidget);
    expect(_key('dantai-question-tooth'), findsOneWidget);
    await _see(tester, find.textContaining('pain lower left back tooth'));
    // Nothing is in the case file yet.
    expect(await env.repos.clinical.medicalHistories(testPatientId), isEmpty);

    // A question can be skipped; the rest are answered aloud.
    await _tap(tester, 'dantai-skip-tooth');
    expect(_key('dantai-question-tooth'), findsNothing);
    await _dictate(tester, env);
    expect(find.text(DantaiStrings.questionsTitle), findsNothing);
    expect(env.backend.requests.last.skippedQuestionIds, ['tooth']);
    expect(env.backend.requests.last.transcript, contains('tooth 36 diabetic'));

    // Review: every part is shown, editable and optional.
    await _tap(tester, 'dantai-review');
    expect(env.location, '/patients/$testPatientId/dantai/review');
    expect(find.text('Pain in 36 for 3 days'), findsOneWidget);
    await tester.enterText(
      _key('dantai-note-chiefComplaint'),
      'Pain in 36 for 3 days, worse at night',
    );
    // Typing scrolls the caret into view; the list takes no taps meanwhile.
    await settle(tester);
    await _tap(tester, 'dantai-note-tick-treatmentPlan');

    await _see(tester, find.text('Allergy: Penicillin (rash)'));
    expect(find.text('Diabetes: yes, HbA1c 7.2'), findsOneWidget);
    // "Not pregnant" with nothing on file is not a change.
    expect(find.textContaining('Pregnant'), findsNothing);
    // The dictated penicillin allergy blocks the dictated amoxicillin.
    await _see(tester, find.textContaining('Ibuprofen 400 mg'));
    expect(find.textContaining('Allergy on file: Penicillin'), findsOneWidget);
    expect(find.text(DantaiStrings.approveThenRx), findsOneWidget);
    await _tap(tester, 'dantai-approve');

    // Saved: the edited note without the unticked section, unsigned.
    final notes = await _notes(env);
    expect(notes, hasLength(1));
    expect(
      notes.single.chiefComplaint,
      'Pain in 36 for 3 days, worse at night',
    );
    expect(notes.single.provisionalDiagnosis, 'Irreversible pulpitis 36');
    expect(notes.single.freeText, isNull);
    expect(notes.single.signedAt, isNull);
    // Saved: the history with the dictated answers.
    final history = (await env.repos.clinical.latestMedicalHistory(
      testPatientId,
    ))!;
    expect(history.diabetes, isTrue);
    expect(history.hba1c, 7.2);
    expect(history.pregnant, isFalse);
    expect(history.allergies.single.substance, 'Penicillin');
    expect(history.allergies.single.allergyGroup, 'penicillin');

    // The prescription opens with the one safe line, still to be issued.
    expect(env.location, '/patients/$testPatientId/prescriptions/new');
    expect(find.byType(RxLineTile), findsOneWidget);
    expect(find.textContaining('IBUPROFEN'), findsOneWidget);
    expect(find.textContaining('AMOXICILLIN'), findsNothing);
    expect(
      await env.repos.prescriptions.prescriptionsForPatient(testPatientId),
      isEmpty,
    );
    await _tap(tester, 'rx-save');
    await settle(tester, frames: 12);
    final issued = await env.repos.prescriptions.prescriptionsForPatient(
      testPatientId,
    );
    expect(issued.single.lines.single.genericName, 'IBUPROFEN');
    expect(issued.single.lines.single.frequency, '1-0-1');
    expect(issued.single.lines.single.durationDays, 3);
    expect(issued.single.prescriberRegistrationNumber, 'A-12345');
    expect(issued.single.diagnosis, 'Irreversible pulpitis 36');

    // The dictation is gone from the phone.
    expect(
      env.container.read(dantaiSessionProvider(testPatientId)).isEmpty,
      isTrue,
    );
  });

  testWidgets('a note-only dictation saves and returns to the patient', (
    tester,
  ) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('review after extraction healing well');
    env.backend.drafts.add(
      const DraftResult(
        draft: CaseDraft(
          note: {
            'chiefComplaint': 'Review after extraction',
            'treatmentDone': 'Socket healing well',
          },
        ),
      ),
    );
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    expect(find.text(DantaiStrings.questionsTitle), findsNothing);
    await _tap(tester, 'dantai-review');
    expect(find.text(DantaiStrings.approve), findsOneWidget);
    expect(find.text(DantaiStrings.rxSection), findsNothing);
    expect(find.text(DantaiStrings.historySection), findsNothing);
    await _tap(tester, 'dantai-approve');

    expect(env.location, '/patients/$testPatientId');
    expect(find.text(DantaiStrings.saved), findsOneWidget);
    final notes = await _notes(env);
    expect(notes.single.treatmentDone, 'Socket healing well');
    expect(await env.repos.clinical.medicalHistories(testPatientId), isEmpty);
  });

  testWidgets('unticking everything saves nothing', (tester) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('routine check');
    env.backend.drafts.add(
      const DraftResult(
        draft: CaseDraft(note: {'chiefComplaint': 'Routine check'}),
      ),
    );
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    await _tap(tester, 'dantai-review');
    await _tap(tester, 'dantai-note-tick-chiefComplaint');
    await _tap(tester, 'dantai-approve');
    expect(find.text(DantaiStrings.nothingToSave), findsOneWidget);
    expect(env.location, '/patients/$testPatientId/dantai/review');
    expect(await _notes(env), isEmpty);
  });

  testWidgets('a recorded condition dictated as "no" is not pre-ticked', (
    tester,
  ) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    await env.repos.clinical.recordMedicalHistory(
      testCtx,
      MedicalHistory(
        id: 'mh-1',
        clinicId: testClinicId,
        patientId: testPatientId,
        recordedAt: testNow,
        recordedBy: testDentistId,
        diabetes: true,
        allergies: const [AllergyEntry(substance: 'Sulfa')],
        createdAt: testNow,
      ),
    );
    env.backend.heard.add('not diabetic no allergies');
    env.backend.drafts.add(
      const DraftResult(
        draft: CaseDraft(
          note: {'chiefComplaint': 'Check-up'},
          history: HistoryPatch(
            answers: [HistoryAnswer(key: 'diabetes', yes: false)],
            noKnownAllergies: true,
          ),
        ),
      ),
    );
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    await _tap(tester, 'dantai-review');
    expect(
      find.text('Diabetes: on file as yes, dictated as no'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<CheckboxListTile>(_key('dantai-history-answer:diabetes'))
          .value,
      isFalse,
    );
    expect(find.textContaining('but on file: Sulfa'), findsOneWidget);
    await _tap(tester, 'dantai-approve');
    // The file still says diabetic and allergic: nothing was ticked.
    final histories = await env.repos.clinical.medicalHistories(testPatientId);
    expect(histories, hasLength(1));
    expect(histories.single.diabetes, isTrue);
  });
}
