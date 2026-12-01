/// dantAI from the home screen: the dentist says the patient's name, picks
/// the file from the matches, and the dictation moves to that patient. The
/// clinic has Asha Rao (36 at [testNow]); tests add other patients.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dantai_session.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:ampdent_mobile/features/dantai/patient_pick.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_env.dart' show AppTestEnv;
import 'dantai_test_env.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

Future<void> _dictate(WidgetTester tester, DantaiTestEnv env) async {
  await _tap(tester, 'dantai-mic');
  env.microphone.speak(sentence());
  await settle(tester);
  await _tap(tester, 'dantai-mic');
}

Future<List<ClinicalNote>> _notes(DantaiTestEnv env, String patientId) async {
  final visit = await env.repos.appointments.openVisit(patientId);
  if (visit == null) return const [];
  return env.repos.clinical.notesForVisit(visit.id);
}

DraftResult _draft({
  String? name,
  int? age,
  Sex? sex,
  String? phone,
  List<DictatedRxLine> rx = const [],
  List<DraftQuestion> questions = const [],
}) => DraftResult(
  draft: CaseDraft(
    note: const {'chiefComplaint': 'Unable to chew properly'},
    prescription: rx,
  ),
  questions: questions,
  spoken: SpokenIdentity(name: name, ageYears: age, sex: sex, phone: phone),
);

/// Text in the form field with [key].
String _field(WidgetTester tester, String key) => tester
    .widget<EditableText>(
      find.descendant(of: _key(key), matching: find.byType(EditableText)),
    )
    .controller
    .text;

Future<void> _addPatient(
  DantaiTestEnv env,
  String id,
  String first,
  String? last, {
  DateTime? born,
}) async {
  await env.repos.patients.upsert(
    testCtx,
    testPatient(
      id: id,
      patientNumber: await env.repos.clinics.nextPatientNumber(testCtx),
      firstName: first,
      lastName: last,
      dateOfBirth: born,
    ),
  );
}

void main() {
  group('the session without a patient', () {
    late DantaiTestEnv env;
    late DantaiSessionNotifier home;

    DantaiSessionState state(String? patientId) =>
        env.container.read(dantaiSessionProvider(patientId));

    setUp(() async {
      env = await DantaiTestEnv.open();
      env.container.listen(dantaiSessionProvider(null), (_, _) {});
      env.container.listen(dantaiSessionProvider(testPatientId), (_, _) {});
      home = env.container.read(dantaiSessionProvider(null).notifier);
    });
    tearDown(() => env.close());

    Future<void> dictate() async {
      await home.start();
      env.microphone.speak(sentence());
      await flush();
      await home.stop();
    }

    test(
      'tells the server nothing about any patient and asks nothing yet',
      () async {
        env.backend.heard.add('patient name asha amoxicillin five hundred');
        env.backend.drafts.add(
          _draft(
            name: 'Asha',
            rx: const [DictatedRxLine(drug: 'Amoxicillin', strength: '500 mg')],
            questions: const [DraftQuestion(id: 'tooth', text: 'Which tooth?')],
          ),
        );
        await dictate();

        expect(env.backend.requests.single.toJson()['context'], {
          'ageYears': null,
          'sex': 'unspecified',
          'historyOnFile': false,
          'conditions': <String>[],
          'allergies': <String>[],
          'medications': <String>[],
        });
        expect(state(null).hasDraft, isTrue);
        expect(state(null).spoken.name, 'Asha');
        // Allergies, pregnancy and the missing dose depend on whose file it is.
        expect(state(null).questions, isEmpty);
        expect(home.canHandOff, isTrue);
      },
    );

    test('hands the dictation to the chosen patient, whose questions are '
        'then asked', () async {
      env.backend.heard.add('patient name asha amoxicillin five hundred');
      env.backend.drafts.add(
        _draft(
          name: 'Asha',
          rx: const [DictatedRxLine(drug: 'Amoxicillin', strength: '500 mg')],
          questions: const [
            // Asked without knowing the patient: the app decides this one.
            DraftQuestion(
              id: 'allergies',
              text: 'Does the patient have allergies?',
            ),
            DraftQuestion(id: 'tooth', text: 'Which tooth?'),
          ],
        ),
      );
      await dictate();
      final id = home.sessionId;
      final speech = state(null).speech;

      final handoff = (await home.handOff())!;
      await env.container
          .read(dantaiSessionProvider(testPatientId).notifier)
          .take(handoff);

      expect(state(null).isEmpty, isTrue);
      expect(home.sessionId, isNot(id));
      final theirs = state(testPatientId);
      expect(
        env.container
            .read(dantaiSessionProvider(testPatientId).notifier)
            .sessionId,
        id,
      );
      expect(
        theirs.transcriptText,
        'patient name asha amoxicillin five hundred',
      );
      expect(theirs.draft.note['chiefComplaint'], 'Unable to chew properly');
      expect(theirs.spoken.name, 'Asha');
      expect(theirs.speech, speech);
      expect(theirs.drafts, 1);
      // A woman of 36 with no history on file and a drug dictated.
      expect(
        [for (final q in theirs.questions) q.id],
        [
          QuestionIds.allergies,
          QuestionIds.pregnancy,
          QuestionIds.rxLine('Amoxicillin'),
          'tooth',
        ],
      );
      expect(
        theirs.questions.first.text,
        isNot('Does the patient have allergies?'),
      );
    });

    test('is not handed over before there is a draft or while a clip is '
        'unsent', () async {
      expect(home.canHandOff, isFalse);
      expect(await home.handOff(), isNull);

      env.backend.failNextClip = const DantaiException(DantaiFailure.offline);
      await dictate();
      expect(state(null).failure, DantaiFailure.offline);
      expect(home.canHandOff, isFalse);
      expect(await home.handOff(), isNull);
    });
  });

  group('patientCandidatesProvider', () {
    late DantaiTestEnv env;

    setUp(() async {
      env = await DantaiTestEnv.open();
      env.container.listen(dantaiSessionProvider(null), (_, _) {});
      env.container.listen(patientCandidatesProvider, (_, _) {});
    });
    tearDown(() => env.close());

    Future<PatientCandidates> after(String? name, {int? age}) async {
      final home = env.container.read(dantaiSessionProvider(null).notifier);
      await home.discard();
      env.backend.heard.add('something');
      env.backend.drafts
        ..clear()
        ..add(_draft(name: name, age: age));
      await home.start();
      env.microphone.speak(sentence());
      await flush();
      await home.stop();
      return env.container.read(patientCandidatesProvider.future);
    }

    test(
      'offers the files the name can mean, the age that was said first',
      () async {
        await _addPatient(
          env,
          'asha-child',
          'Asha',
          'Reddy',
          born: DateTime.utc(2017),
        );
        await _addPatient(env, 'ramesh', 'Ramesh', 'Kumar');

        final asha = await after('Asha');
        expect(
          {for (final p in asha.patients) p.id},
          {testPatientId, 'asha-child'},
        );
        expect(asha.similarOnly, isFalse);

        final child = await after('Asha', age: 9);
        expect(
          [for (final p in child.patients) p.id],
          ['asha-child', testPatientId],
        );
        final adult = await after('Asha', age: 36);
        expect(adult.patients.first.id, testPatientId);

        final misheard = await after('Rakesh');
        expect([for (final p in misheard.patients) p.id], ['ramesh']);
        expect(misheard.similarOnly, isTrue);

        expect((await after('Zubin')).patients, isEmpty);
        final unnamed = await after(null, age: 36);
        expect(unnamed.patients, isEmpty);
        expect(unnamed.spoken.ageYears, 36);
      },
    );
  });

  group('on screen', () {
    testWidgets('say the name, pick the file, review and approve', (
      tester,
    ) async {
      final env = await DantaiTestEnv.open();
      addTearDown(env.close);
      await _addPatient(env, 'ramesh', 'Ramesh', 'Kumar');
      env.backend.heard.add('patient name asha cannot chew properly');
      env.backend.drafts.add(_draft(name: 'Asha', age: 36));
      await env.pumpApp(tester);
      env.router.go('/dantai');
      await settle(tester);
      expect(find.text(DantaiStrings.introHome), findsOneWidget);
      expect(_key('dantai-pick'), findsNothing);

      await _dictate(tester, env);
      expect(find.text(DantaiStrings.pickTitle), findsOneWidget);
      expect(
        find.text('You said "Asha, 36". Tap the patient.'),
        findsOneWidget,
      );
      expect(_key('dantai-pick-$testPatientId'), findsOneWidget);
      expect(_key('dantai-pick-ramesh'), findsNothing);
      expect(_key('dantai-pick-search'), findsOneWidget);
      // Nothing can be reviewed or saved before a file is chosen.
      expect(_key('dantai-review'), findsNothing);

      await _tap(tester, 'dantai-pick-$testPatientId');
      expect(env.location, '/patients/$testPatientId/dantai');
      expect(tester.widget<Text>(_key('dantai-patient-name')).data, 'Asha Rao');
      expect(_key('dantai-patient-check'), findsNothing);
      expect(env.container.read(dantaiSessionProvider(null)).isEmpty, isTrue);

      await _tap(tester, 'dantai-review');
      await _tap(tester, 'dantai-approve');
      expect(find.byType(ConfirmSheet), findsNothing);
      final note = (await _notes(env, testPatientId)).single;
      expect(note.chiefComplaint, 'Unable to chew properly');
      expect(await _notes(env, 'ramesh'), isEmpty);
    });

    testWidgets('a misheard name offers look-alikes; a namesake of another '
        'age brings the warning along', (tester) async {
      final env = await DantaiTestEnv.open();
      addTearDown(env.close);
      await _addPatient(env, 'ramesh', 'Ramesh', 'Kumar');
      env.backend.heard.add('patient name rakesh aged nine');
      env.backend.drafts.add(_draft(name: 'Rakesh', age: 9));
      await env.pumpApp(tester);
      env.router.go('/dantai');
      await settle(tester);
      await _dictate(tester, env);

      expect(
        find.text(
          'You said "Rakesh, 9". No patient of that name is on file. '
          'Similar names:',
        ),
        findsOneWidget,
      );
      await _tap(tester, 'dantai-pick-ramesh');
      expect(env.location, '/patients/ramesh/dantai');
      // Ramesh Kumar is 36 and is not called Rakesh: the dentist is told.
      expect(_key('dantai-patient-check'), findsOneWidget);
      expect(
        find.textContaining(
          'You said "Rakesh, 9". This file is Ramesh Kumar, 36.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('no name heard: the card says so and offers the search', (
      tester,
    ) async {
      final env = await DantaiTestEnv.open();
      addTearDown(env.close);
      env.backend.heard.add('cannot chew properly');
      env.backend.drafts.add(_draft());
      await env.pumpApp(tester);
      env.router.go('/dantai');
      await settle(tester);
      await _dictate(tester, env);

      expect(
        find.text(
          'No patient name was heard. Say the name, or find the patient.',
        ),
        findsOneWidget,
      );
      expect(_key('dantai-pick-$testPatientId'), findsNothing);
      expect(_key('dantai-pick-search'), findsOneWidget);
    });

    testWidgets('a patient who already has an unsaved dictation is asked '
        'about before it is replaced', (tester) async {
      final env = await DantaiTestEnv.open();
      addTearDown(env.close);
      // An earlier dictation in Asha's own file, never approved.
      env.backend.heard.add('old dictation');
      env.backend.drafts.add(
        const DraftResult(draft: CaseDraft(note: {'advice': 'Old advice'})),
      );
      await env.pumpApp(tester);
      await _tap(tester, 'qa-dantai');
      await _dictate(tester, env);
      expect(
        env.container.read(dantaiSessionProvider(testPatientId)).hasDraft,
        isTrue,
      );

      env.backend.heard.add('patient name asha cannot chew properly');
      env.backend.drafts
        ..clear()
        ..add(_draft(name: 'Asha'));
      env.router.go('/dantai');
      await settle(tester);
      await _dictate(tester, env);

      await _tap(tester, 'dantai-pick-$testPatientId');
      expect(find.text('Replace the dictation for Asha Rao?'), findsOneWidget);
      await tester.tap(find.text(DantaiStrings.replaceCancel));
      await settle(tester);
      expect(env.location, '/dantai');
      expect(
        env.container.read(dantaiSessionProvider(testPatientId)).draft.note,
        {'advice': 'Old advice'},
      );
      expect(env.container.read(dantaiSessionProvider(null)).hasDraft, isTrue);

      await _tap(tester, 'dantai-pick-$testPatientId');
      await tester.tap(find.text(DantaiStrings.replaceConfirm));
      await settle(tester, frames: 10);
      expect(env.location, '/patients/$testPatientId/dantai');
      expect(
        env.container.read(dantaiSessionProvider(testPatientId)).draft.note,
        {'chiefComplaint': 'Unable to chew properly'},
      );
    });
  });

  group('a patient with no file', () {
    testWidgets('is added from what was said, checked on the form, and gets '
        'the dictation', (tester) async {
      final env = await DantaiTestEnv.open();
      addTearDown(env.close);
      env.backend.heard.add('patient name ramesh kumar thirty two male');
      env.backend.drafts.add(
        _draft(
          name: 'Mr Ramesh Kumar',
          age: 32,
          sex: Sex.male,
          phone: '9876501234',
        ),
      );
      await env.pumpApp(tester);
      env.router.go('/dantai');
      await settle(tester);
      await _dictate(tester, env);
      expect(
        find.text(
          'You said "Mr Ramesh Kumar, 32". No patient of that name is on '
          'file. Find the patient, or add them as a new patient.',
        ),
        findsOneWidget,
      );

      await _tap(tester, 'dantai-pick-new');
      expect(env.location, '/patients/new');
      expect(_field(tester, 'patient-first-name'), 'Ramesh');
      expect(_field(tester, 'patient-last-name'), 'Kumar');
      expect(_field(tester, 'patient-approx-age'), '32');
      expect(_field(tester, 'patient-phone'), '9876501234');
      // Nothing exists until the dentist saves the form.
      expect(await env.repos.patients.count(testClinicId), 1);

      await _tap(tester, 'patient-save');
      await settle(tester, frames: 12);
      final created = (await env.repos.patients.search(
        testClinicId,
        'Ramesh',
      )).single;
      expect(created.displayName, 'Ramesh Kumar');
      expect(created.sex, Sex.male);
      expect(created.phone, contains('9876501234'));
      expect(created.ageYears(testNow)?.floor(), 32);
      expect(env.location, '/patients/${created.id}/dantai');
      expect(
        tester.widget<Text>(_key('dantai-patient-name')).data,
        'Ramesh Kumar',
      );
      expect(_key('dantai-patient-check'), findsNothing);
      expect(env.container.read(dantaiSessionProvider(null)).isEmpty, isTrue);

      await _tap(tester, 'dantai-review');
      await _tap(tester, 'dantai-approve');
      final note = (await _notes(env, created.id)).single;
      expect(note.chiefComplaint, 'Unable to chew properly');
      expect(await _notes(env, testPatientId), isEmpty);
    });

    testWidgets('a child gets no file without a guardian, and leaving the '
        'form keeps the dictation', (tester) async {
      final env = await DantaiTestEnv.open();
      addTearDown(env.close);
      env.backend.heard.add('patient name anita nine years');
      env.backend.drafts.add(
        _draft(name: 'Anita', age: 9, phone: '9876501234'),
      );
      await env.pumpApp(tester);
      env.router.go('/dantai');
      await settle(tester);
      await _dictate(tester, env);

      await _tap(tester, 'dantai-pick-new');
      expect(_field(tester, 'patient-first-name'), 'Anita');
      expect(_field(tester, 'patient-approx-age'), '9');
      await _tap(tester, 'patient-save');
      await settle(tester, frames: 12);
      expect(env.location, '/patients/new');
      expect(await env.repos.patients.count(testClinicId), 1);

      env.router.pop();
      await settle(tester);
      expect(env.location, '/dantai');
      expect(env.container.read(dantaiSessionProvider(null)).hasDraft, isTrue);
      expect(_key('dantai-pick-new'), findsOneWidget);
    });

    test('the form is filled only with what was said', () {
      final all = newPatientFormFrom(
        const SpokenIdentity(
          name: 'Mrs Sunita Rao',
          ageYears: 41,
          sex: Sex.female,
          phone: '9876501234',
        ),
      );
      expect(
        [all.firstName, all.lastName, all.approxAgeYears, all.sex, all.phone],
        ['Sunita', 'Rao', 41, Sex.female, '9876501234'],
      );
      final none = newPatientFormFrom(const SpokenIdentity());
      expect(
        [
          none.firstName,
          none.lastName,
          none.approxAgeYears,
          none.sex,
          none.phone,
        ],
        ['', '', null, Sex.unspecified, ''],
      );
      expect(none.guardianName, '');
      expect(none.dateOfBirth, isNull);
    });
  });

  testWidgets('the home screen has a dantAI button that opens the dictation', (
    tester,
  ) async {
    final env = await AppTestEnv.open();
    addTearDown(env.close);
    await env.pumpApp(tester);
    await tester.ensureVisible(_key('qa-dantai-home'));
    await tester.pump();
    await tester.tap(_key('qa-dantai-home'));
    await settle(tester, frames: 10);
    expect(env.location, '/dantai');
    expect(_key('dantai-mic'), findsOneWidget);
  });
}
