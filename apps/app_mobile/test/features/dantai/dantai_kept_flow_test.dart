/// On the screens: a correction made on the review page is still there
/// after "Dictate more" and after the app was closed, and a dictation that
/// is waiting for approval is found again.
library;

import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dantai_session.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:ampdent_mobile/features/dantai/dictation_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../../packages/ui/test/text_fit.dart';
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

String _field(WidgetTester tester, String section) =>
    tester.widget<TextField>(_key('dantai-note-$section')).controller!.text;

Future<List<ClinicalNote>> _notes(DantaiTestEnv env) async {
  final visit = await env.repos.appointments.openVisit(testPatientId);
  if (visit == null) return const [];
  return env.repos.clinical.notesForVisit(visit.id);
}

/// The app is closed and opened again, on the patient's page.
Future<DantaiTestEnv> _reopen(WidgetTester tester, DantaiTestEnv env) async {
  await settle(tester);
  // The old app goes first: its pages must not outlive its providers.
  await tester.pumpWidget(const SizedBox.shrink());
  final next = env.restart();
  await next.pumpApp(tester);
  return next;
}

const _first = DraftResult(
  draft: CaseDraft(
    note: {
      'chiefComplaint': 'Pain in lower left back tooth for 3 days',
      'provisionalDiagnosis': 'Irreversible pulpitis',
    },
  ),
);

/// The same dictation with more said: the complaint is written again with
/// the new detail, the diagnosis is word for word the same, a plan is new.
const _second = DraftResult(
  draft: CaseDraft(
    note: {
      'chiefComplaint':
          'Pain in lower left back tooth for 3 days, worse on cold drinks',
      'provisionalDiagnosis': 'Irreversible pulpitis',
      'treatmentPlan': 'Root canal treatment',
    },
  ),
);

const _corrected = 'Pain in lower right back tooth for 3 days';

void main() {
  setUpAll(loadRoboto);

  /// Dictates once and corrects the complaint on the review page.
  Future<DantaiTestEnv> correctedReview(WidgetTester tester) async {
    final env = await DantaiTestEnv.open();
    env.backend.heard.addAll(['pain lower left three days', 'worse on cold']);
    env.backend.drafts.addAll([_first, _second]);
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    await _tap(tester, 'dantai-review');
    await tester.enterText(_key('dantai-note-chiefComplaint'), _corrected);
    await settle(tester);
    return env;
  }

  testWidgets('"Dictate more" keeps a correction and offers the new text', (
    tester,
  ) async {
    final env = await correctedReview(tester);
    addTearDown(env.close);
    await _tap(tester, 'dantai-note-tick-provisionalDiagnosis');

    await _tap(tester, 'dantai-dictate-more');
    expect(env.location, '/patients/$testPatientId/dantai');
    await _dictate(tester, env);
    await _tap(tester, 'dantai-review');

    // The correction is still in the field; what dantAI wrote from the
    // longer dictation is offered under it, not put in its place.
    expect(_field(tester, 'chiefComplaint'), _corrected);
    expect(_key('dantai-note-newer-chiefComplaint'), findsOneWidget);
    expect(find.textContaining('worse on cold drinks'), findsOneWidget);
    expect(smallPhoneFaults(tester), isEmpty);
    // The tick that was taken off is still off; the new section is there.
    expect(
      tester
          .widget<Checkbox>(_key('dantai-note-tick-provisionalDiagnosis'))
          .value,
      isFalse,
    );
    expect(_field(tester, 'treatmentPlan'), 'Root canal treatment');
    // A section that was not corrected and reads the same has no offer.
    expect(_key('dantai-note-newer-provisionalDiagnosis'), findsNothing);

    await _tap(tester, 'dantai-note-keep-chiefComplaint');
    expect(_key('dantai-note-newer-chiefComplaint'), findsNothing);
    expect(_field(tester, 'chiefComplaint'), _corrected);

    await _tap(tester, 'dantai-approve');
    final note = (await _notes(env)).single;
    expect(note.chiefComplaint, _corrected);
    expect(note.provisionalDiagnosis, isNull);
    expect(note.freeText, 'Root canal treatment');
  });

  testWidgets('the new text can be taken in place of the correction', (
    tester,
  ) async {
    final env = await correctedReview(tester);
    addTearDown(env.close);
    await _tap(tester, 'dantai-dictate-more');
    await _dictate(tester, env);
    await _tap(tester, 'dantai-review');

    await _tap(tester, 'dantai-note-use-chiefComplaint');
    expect(_key('dantai-note-newer-chiefComplaint'), findsNothing);
    expect(_field(tester, 'chiefComplaint'), contains('worse on cold drinks'));
    // Back and forth once more: nothing is offered for a section that now
    // reads as the draft does.
    await _tap(tester, 'dantai-dictate-more');
    await _tap(tester, 'dantai-review');
    expect(_key('dantai-note-newer-chiefComplaint'), findsNothing);

    await _tap(tester, 'dantai-approve');
    final note = (await _notes(env)).single;
    expect(note.chiefComplaint, contains('worse on cold drinks'));
  });

  testWidgets('an offer that was turned down is not made again', (
    tester,
  ) async {
    final env = await correctedReview(tester);
    addTearDown(env.close);
    await _tap(tester, 'dantai-dictate-more');
    await _dictate(tester, env);
    await _tap(tester, 'dantai-review');
    await _tap(tester, 'dantai-note-keep-chiefComplaint');

    await _tap(tester, 'dantai-dictate-more');
    await _tap(tester, 'dantai-review');
    expect(_field(tester, 'chiefComplaint'), _corrected);
    expect(_key('dantai-note-newer-chiefComplaint'), findsNothing);
  });

  testWidgets('the app closed during the review: draft, correction and ticks '
      'are there when it opens again', (tester) async {
    var env = await correctedReview(tester);
    addTearDown(() => env.close());
    await _tap(tester, 'dantai-note-tick-provisionalDiagnosis');
    final id = env.container
        .read(dantaiSessionProvider(testPatientId).notifier)
        .sessionId;

    env = await _reopen(tester, env);
    expect(env.location, '/patients/$testPatientId');
    expect(await _notes(env), isEmpty);

    // The dictation page says what it is and where it came from.
    await _tap(tester, 'qa-dantai');
    expect(_key('dantai-restored'), findsOneWidget);
    expect(find.text('Note: 2 sections'), findsOneWidget);
    expect(find.textContaining('pain lower left three days'), findsOneWidget);
    expect(smallPhoneFaults(tester), isEmpty);

    await _tap(tester, 'dantai-review');
    expect(_key('dantai-restored'), findsOneWidget);
    expect(_field(tester, 'chiefComplaint'), _corrected);
    expect(
      tester
          .widget<Checkbox>(_key('dantai-note-tick-provisionalDiagnosis'))
          .value,
      isFalse,
    );
    expect(smallPhoneFaults(tester), isEmpty);

    await _tap(tester, 'dantai-approve');
    final note = (await _notes(env)).single;
    expect(note.chiefComplaint, _corrected);
    expect(note.provisionalDiagnosis, isNull);
    // The approval is audited as one dictation, corrected by the dentist.
    final audit = await env.repos.audit.forEntity(
      testClinicId,
      'ClinicalNote',
      note.id,
    );
    final dantai =
        audit.where((e) => e.after?['dantai'] != null).single.after!['dantai']!
            as Map;
    expect(dantai['sessionId'], id);
    expect(dantai['editedSections'], ['chiefComplaint']);
    // Approved: nothing of it waits on the phone any more.
    await settle(tester);
    expect((env.store as MemoryDictationStore).kept, isEmpty);
  });

  testWidgets('a medical-history tick set by the dentist comes back as it was '
      'left, not as it first stood', (tester) async {
    var env = await DantaiTestEnv.open();
    addTearDown(() => env.close());
    // On file: asthma. Dictated: an allergy and diabetes (ticked at first),
    // and no asthma (a "no" against the file is never ticked at first).
    await env.repos.clinical.recordMedicalHistory(
      testCtx,
      MedicalHistory(
        id: 'mh-asthma',
        clinicId: testClinicId,
        patientId: testPatientId,
        recordedAt: testNow,
        recordedBy: testDentistId,
        asthma: true,
        createdAt: testNow,
      ),
    );
    env.backend.heard.add('allergic to penicillin diabetic no asthma');
    env.backend.drafts.add(
      const DraftResult(
        draft: CaseDraft(
          note: {'chiefComplaint': 'Pain'},
          history: HistoryPatch(
            answers: [
              HistoryAnswer(key: 'diabetes', yes: true),
              HistoryAnswer(key: 'asthma', yes: false),
            ],
            allergies: [DictatedAllergy(substance: 'Penicillin')],
          ),
        ),
      ),
    );
    bool ticked(String id) =>
        tester.widget<CheckboxListTile>(_key('dantai-history-$id')).value!;

    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    await _tap(tester, 'dantai-review');
    expect(ticked('allergy:penicillin'), isTrue);
    expect(ticked('answer:diabetes'), isTrue);
    expect(ticked('answer:asthma'), isFalse);
    await _tap(tester, 'dantai-history-allergy:penicillin');
    await _tap(tester, 'dantai-history-answer:asthma');

    void expectAsLeft() {
      expect(ticked('allergy:penicillin'), isFalse);
      expect(ticked('answer:asthma'), isTrue);
      expect(ticked('answer:diabetes'), isTrue);
    }

    await _tap(tester, 'dantai-dictate-more');
    await _tap(tester, 'dantai-review');
    expectAsLeft();

    env = await _reopen(tester, env);
    await _tap(tester, 'qa-dantai');
    await _tap(tester, 'dantai-review');
    expectAsLeft();

    await _tap(tester, 'dantai-approve');
    final saved = await env.repos.clinical.latestMedicalHistory(testPatientId);
    expect(saved!.allergies, isEmpty);
    expect(saved.diabetes, isTrue);
    expect(saved.asthma, isFalse);
  });

  testWidgets('a dictation waiting for approval is listed on the home page '
      'and opens from there', (tester) async {
    var env = await DantaiTestEnv.open();
    addTearDown(() => env.close());
    env.backend.heard.add('pain lower left three days');
    env.backend.drafts.add(_first);
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);

    env = await _reopen(tester, env);
    unawaited(env.router.push('/dantai'));
    await settle(tester);
    expect(find.text(DantaiStrings.keptTitle), findsOneWidget);
    expect(find.text('Asha Rao'), findsOneWidget);
    expect(find.textContaining('Dictated 25 Oct 2026'), findsOneWidget);
    expect(smallPhoneFaults(tester), isEmpty);

    await _tap(tester, 'dantai-kept-$testPatientId');
    expect(env.location, '/patients/$testPatientId/dantai');
    expect(find.text('Note: 2 sections'), findsOneWidget);

    // Thrown away there: the home page no longer lists it.
    await _tap(tester, 'dantai-discard');
    await _tap(tester, 'dantai-discard-confirm');
    env.router.pop();
    await settle(tester);
    expect(env.location, '/dantai');
    expect(find.text(DantaiStrings.keptTitle), findsNothing);
    expect(find.text(DantaiStrings.introHome), findsOneWidget);
  });

  testWidgets('speech the app closed on before it was text is reported', (
    tester,
  ) async {
    var env = await DantaiTestEnv.open();
    addTearDown(() => env.close());
    env.backend.heard.add('pain lower left three days');
    env.backend.drafts.add(_first);
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    // No connection for the next sentence: it waits as audio only.
    env.backend.failNextClip = const DantaiException(DantaiFailure.offline);
    await _tap(tester, 'dantai-mic');
    env.microphone.speak(sentence());
    await settle(tester);
    expect(find.textContaining('No connection'), findsOneWidget);

    env = await _reopen(tester, env);
    await _tap(tester, 'qa-dantai');
    expect(_key('dantai-lost-speech'), findsOneWidget);
    expect(find.textContaining('That part is lost'), findsOneWidget);
    expect(find.text('Note: 2 sections'), findsOneWidget);
    expect(smallPhoneFaults(tester), isEmpty);
  });

  testWidgets('a home dictation does not silently replace one that was kept '
      'for the patient', (tester) async {
    var env = await DantaiTestEnv.open();
    addTearDown(() => env.close());
    env.backend.heard.add('pain lower left three days');
    env.backend.drafts.add(_first);
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);

    // A new launch: the patient's dictation is on the phone, not in memory.
    env = await _reopen(tester, env);
    env.backend.heard.add('asha rao review visit');
    env.backend.drafts.add(
      const DraftResult(
        draft: CaseDraft(note: {'chiefComplaint': 'Review visit'}),
        spoken: SpokenIdentity(name: 'Asha Rao'),
      ),
    );
    unawaited(env.router.push('/dantai'));
    await settle(tester);
    await _dictate(tester, env);
    await _tap(tester, 'dantai-pick-$testPatientId');
    expect(find.text('Replace the dictation for Asha Rao?'), findsOneWidget);
    await tester.tap(find.text(DantaiStrings.replaceCancel));
    await settle(tester);
    expect(env.location, '/dantai');
    expect(
      env.container
          .read(dantaiSessionProvider(testPatientId))
          .draft
          .note['chiefComplaint'],
      contains('lower left'),
    );
  });
}
