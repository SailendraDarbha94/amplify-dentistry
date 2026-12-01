/// The wrong-file check in the app: a dictation that names someone other
/// than the open patient (Asha Rao, 36 at [testNow]) warns on the dictation
/// and review pages and asks before anything is saved.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dantai_session.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:ampdent_mobile/features/dantai/patient_check_provider.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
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

Future<void> _dictate(WidgetTester tester, DantaiTestEnv env) async {
  await _tap(tester, 'dantai-mic');
  env.microphone.speak(sentence());
  await settle(tester);
  await _tap(tester, 'dantai-mic');
}

Future<List<ClinicalNote>> _notes(DantaiTestEnv env) async {
  final visit = await env.repos.appointments.openVisit(testPatientId);
  if (visit == null) return const [];
  return env.repos.clinical.notesForVisit(visit.id);
}

/// The dantAI part of the audit entry of [note].
Future<Map<Object?, Object?>> _audit(
  DantaiTestEnv env,
  ClinicalNote note,
) async {
  final events = await env.repos.audit.forEntity(
    testClinicId,
    'ClinicalNote',
    note.id,
  );
  final mine = events.where((e) => e.after?['dantai'] != null).single;
  return mine.after!['dantai']! as Map;
}

DraftResult _draft(SpokenIdentity spoken) => DraftResult(
  draft: const CaseDraft(note: {'chiefComplaint': 'Unable to chew properly'}),
  spoken: spoken,
);

const _warning =
    'Check the patient. You said "Ramesh, 32". This file is Asha Rao, 36.';

void main() {
  testWidgets('a dictation that names someone else warns on both pages and '
      'asks before it is saved', (tester) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('patient name ramesh age thirty two cannot chew');
    env.backend.drafts.add(
      _draft(const SpokenIdentity(name: 'Ramesh', ageYears: 32)),
    );
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    expect(_key('dantai-patient-check'), findsNothing);
    await _dictate(tester, env);

    expect(_key('dantai-patient-check'), findsOneWidget);
    expect(find.textContaining(_warning), findsOneWidget);
    expect(find.textContaining(DantaiStrings.patientCheckHint), findsOneWidget);

    await _tap(tester, 'dantai-review');
    expect(_key('dantai-patient-check'), findsOneWidget);
    expect(find.textContaining(_warning), findsOneWidget);

    // "Not this patient": nothing is saved and the draft is still there.
    await _tap(tester, 'dantai-approve');
    expect(find.byType(ConfirmSheet), findsOneWidget);
    expect(find.text('Save to Asha Rao?'), findsOneWidget);
    await tester.tap(find.text(DantaiStrings.patientCheckCancel));
    await settle(tester);
    expect(find.byType(ConfirmSheet), findsNothing);
    expect(await _notes(env), isEmpty);
    expect(env.location, '/patients/$testPatientId/dantai/review');
    expect(
      env.container.read(dantaiSessionProvider(testPatientId)).hasDraft,
      isTrue,
    );

    // "Save to this file": saved, and the audit entry says it was asked.
    await _tap(tester, 'dantai-approve');
    await tester.tap(find.text(DantaiStrings.patientCheckConfirm));
    await settle(tester, frames: 10);
    final note = (await _notes(env)).single;
    expect(note.chiefComplaint, 'Unable to chew properly');
    final meta = await _audit(env, note);
    expect(meta['patientCheckOverridden'], ['name', 'age']);
    // Neither the audit entry nor the note carries the name that was said.
    expect(meta.toString(), isNot(contains('Ramesh')));
    expect(note.toJson().toString(), isNot(contains('Ramesh')));
    expect(
      env.container.read(dantaiSessionProvider(testPatientId)).spoken.isEmpty,
      isTrue,
    );
  });

  testWidgets('the open patient named in the dictation raises nothing', (
    tester,
  ) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('patient asha thirty six years cannot chew');
    env.backend.drafts.add(
      _draft(const SpokenIdentity(name: 'Mrs Asha', ageYears: 36)),
    );
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    expect(_key('dantai-patient-check'), findsNothing);
    await _tap(tester, 'dantai-review');
    expect(_key('dantai-patient-check'), findsNothing);
    await _tap(tester, 'dantai-approve');

    expect(find.byType(ConfirmSheet), findsNothing);
    final note = (await _notes(env)).single;
    expect((await _audit(env, note))['patientCheckOverridden'], isEmpty);
  });

  group('patientCheckProvider', () {
    late DantaiTestEnv env;

    setUp(() async {
      env = await DantaiTestEnv.open();
      env.container.listen(dantaiSessionProvider(testPatientId), (_, _) {});
      env.container.listen(patientCheckProvider(testPatientId), (_, _) {});
    });
    tearDown(() => env.close());

    Future<PatientMismatch?> after(SpokenIdentity spoken) async {
      final session = env.container.read(
        dantaiSessionProvider(testPatientId).notifier,
      );
      env.backend.heard.add('something');
      env.backend.drafts
        ..clear()
        ..add(_draft(spoken));
      await session.start();
      env.microphone.speak(sentence());
      await flush();
      await session.stop();
      return env.container.read(patientCheckProvider(testPatientId).future);
    }

    test('follows the latest draft and goes with the dictation', () async {
      final wrong = await after(const SpokenIdentity(name: 'Ramesh'));
      expect(wrong!.parts, {PatientCheckPart.name});
      expect(wrong.fileLabel, 'Asha Rao, 36');

      // The dentist corrects the name aloud; the next draft carries it.
      expect(await after(const SpokenIdentity(name: 'Asha Rao')), isNull);

      final age = await after(const SpokenIdentity(ageYears: 9));
      expect(age!.parts, {PatientCheckPart.age});
      await env.container
          .read(dantaiSessionProvider(testPatientId).notifier)
          .discard();
      expect(
        await env.container.read(patientCheckProvider(testPatientId).future),
        isNull,
      );
    });

    test('nobody named: no check', () async {
      expect(await after(const SpokenIdentity()), isNull);
    });
  });
}
