/// An unapproved dictation outlives the app: what the session keeps on the
/// phone, what a new launch reads back, and when the copy goes.
library;

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dantai_session.dart';
import 'package:ampdent_mobile/features/dantai/dictation_store.dart';
import 'package:ampdent_mobile/features/dantai/kept_dictation.dart';
import 'package:ampdent_mobile/features/dantai/patient_check_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dantai_test_env.dart';

const _draft = DraftResult(
  draft: CaseDraft(
    note: {'chiefComplaint': 'Pain in lower left back tooth for 3 days'},
    prescription: [DictatedRxLine(drug: 'Amoxicillin', strength: '500 mg')],
  ),
  questions: [DraftQuestion(id: 'tooth', text: 'Which tooth?')],
  spoken: SpokenIdentity(name: 'Meera Nair', ageYears: 52),
);

void main() {
  late DantaiTestEnv env;

  DantaiSessionNotifier session([String? patientId = testPatientId]) =>
      env.container.read(dantaiSessionProvider(patientId).notifier);

  DantaiSessionState state([String? patientId = testPatientId]) =>
      env.container.read(dantaiSessionProvider(patientId));

  MemoryDictationStore store() => env.store as MemoryDictationStore;

  KeptDictation? kept([String? patientId = testPatientId]) =>
      store().kept[(testClinicId, patientId)];

  /// Opens the session as a page would, and waits for what was kept.
  Future<void> open([String? patientId = testPatientId]) async {
    env.container.listen(dantaiSessionProvider(patientId), (_, _) {});
    await session(patientId).restored;
  }

  /// Dictates one sentence and stops.
  Future<void> dictate(String text, [String? patientId = testPatientId]) async {
    env.backend.heard.add(text);
    await session(patientId).start();
    env.microphone.speak(sentence());
    await flush();
    await session(patientId).stop();
    await flush();
  }

  /// The app is closed and opened again.
  Future<void> reopen({
    String? patientId = testPatientId,
    DateTime Function()? clock,
  }) async {
    await flush();
    env = env.restart(clock: clock);
    await open(patientId);
  }

  setUp(() async {
    env = await DantaiTestEnv.open();
    env.backend.drafts.add(_draft);
  });
  tearDown(() => env.close());

  test('a dictation the app closed on is there when it opens again', () async {
    await open();
    await dictate('pain lower left back tooth since three days');
    session().skip('tooth');
    final id = session().sessionId;
    final speech = state().speech;
    expect(state().restoredFrom, isNull);

    await reopen();
    expect(state().transcript, ['pain lower left back tooth since three days']);
    expect(state().hasDraft, isTrue);
    expect(state().draft.note['chiefComplaint'], contains('3 days'));
    expect(state().draft.prescription.single.drug, 'Amoxicillin');
    expect(state().phase, DantaiPhase.idle);
    expect(state().failure, isNull);
    // The same dictation on the usage meter, with what it has used so far.
    expect(session().sessionId, id);
    expect(state().speech, speech);
    expect(state().drafts, 1);
    // Skipped stays skipped; the app's own questions are asked again for
    // the file as it is now.
    expect(state().skipped, {'tooth'});
    expect(
      [for (final q in state().questions) q.id],
      ['allergies', 'pregnancy', 'rx:amoxicillin'],
    );
    // The page can say where it came from.
    expect(state().restoredFrom, testNow);
    expect(state().lostSpeech, Duration.zero);
    // No request was made to bring it back.
    expect(env.backend.clips, isEmpty);
    expect(env.backend.requests, isEmpty);
  });

  test(
    'the name that was said still checks the file after a restart',
    () async {
      await open();
      await dictate('meera nair fifty two pain lower left');
      await reopen();
      expect(
        state().spoken,
        const SpokenIdentity(name: 'Meera Nair', ageYears: 52),
      );
      final mismatch = await env.container.read(
        patientCheckProvider(testPatientId).future,
      );
      expect(mismatch, isNotNull);
    },
  );

  test('dictating on after a restart drafts the whole dictation', () async {
    await open();
    await dictate('pain lower left back tooth');
    await reopen();

    env.backend.drafts.add(_draft);
    await dictate('no allergies');
    expect(state().transcript, ['pain lower left back tooth', 'no allergies']);
    expect(
      env.backend.requests.single.transcript,
      'pain lower left back tooth no allergies',
    );
    // Clips carry on from where the dictation stopped, on the same session.
    expect(env.backend.clips.single.sequence, 1);
    expect(env.backend.clips.single.sessionId, session().sessionId);
    expect(state().drafts, 2);
    // It is a dictation of this launch again.
    expect(state().restoredFrom, isNull);
    expect(kept()!.transcript, hasLength(2));
  });

  test('nothing is kept of a session nothing was said in', () async {
    await open();
    await session().start();
    env.microphone.speak([pcm(2000, speech: false)]);
    await flush();
    await session().stop();
    await flush();
    expect(state().nothingHeard, isTrue);
    expect(store().kept, isEmpty);
    expect(store().writes, 0);
  });

  test('discarding removes the copy from the phone', () async {
    await open();
    await dictate('pain lower left back tooth');
    expect(kept(), isNotNull);

    await session().discard();
    await flush();
    expect(store().kept, isEmpty);

    await reopen();
    expect(state().isEmpty, isTrue);
    expect(state().restoredFrom, isNull);
  });

  test('a dictation nobody came back to in seven days is removed', () async {
    await open();
    await dictate('pain lower left back tooth');

    await reopen(clock: () => testNow.add(const Duration(days: 6)));
    expect(state().hasDraft, isTrue);

    await reopen(clock: () => testNow.add(const Duration(days: 8)));
    expect(state().isEmpty, isTrue);
    await flush();
    expect(store().kept, isEmpty);
  });

  test('text heard after the last draft is drafted on "try again"', () async {
    await open();
    await dictate('pain lower left back tooth');
    // The app closes while the dentist is still dictating: the second
    // sentence is text already, the draft has not seen it.
    env.backend.heard.add('amoxicillin five hundred');
    await session().start();
    env.microphone.speak(sentence());
    await flush();
    expect(state().transcript, hasLength(2));
    expect(state().phase, DantaiPhase.listening);

    await reopen();
    expect(state().transcript, hasLength(2));
    expect(env.microphone.isOn, isFalse);
    expect(state().phase, DantaiPhase.idle);
    expect(state().failure, DantaiFailure.failed);

    env.backend.drafts.add(_draft);
    await session().retry();
    expect(state().failure, isNull);
    expect(
      env.backend.requests.single.transcript,
      'pain lower left back tooth amoxicillin five hundred',
    );
    expect(state().drafts, 2);
  });

  test('speech that was never turned into text is reported as lost', () async {
    await open();
    await dictate('pain lower left back tooth');
    // No connection: the next sentence waits as audio, which is not kept.
    env.backend.failNextClip = const DantaiException(DantaiFailure.offline);
    await session().start();
    env.microphone.speak(sentence());
    await flush();
    expect(state().failure, DantaiFailure.offline);
    expect(kept()!.unsent, greaterThan(const Duration(seconds: 1)));

    await reopen();
    expect(state().transcript, ['pain lower left back tooth']);
    expect(state().lostSpeech, greaterThan(const Duration(seconds: 1)));
    // Nothing is left to send, so there is nothing to try again.
    expect(state().failure, isNull);

    // Dictating again ends the notice.
    env.backend.drafts.add(_draft);
    await dictate('amoxicillin five hundred');
    expect(state().lostSpeech, Duration.zero);
    expect(kept()!.unsent, Duration.zero);
  });

  test('corrections made on the review page are kept with it', () async {
    await open();
    await dictate('pain lower left back tooth');
    const edits = ReviewEdits(
      text: {'chiefComplaint': 'Pain in lower right back tooth for 3 days'},
      editedFrom: {
        'chiefComplaint': 'Pain in lower left back tooth for 3 days',
      },
      untickedRx: {'amoxicillin|500 mg'},
    );
    session().review(edits);
    await flush();
    expect(kept()!.review, edits);

    await reopen();
    expect(state().review, edits);
  });

  test(
    'a dictation without a patient is kept until it is given to one',
    () async {
      await open(null);
      await dictate('meera nair fifty two pain lower left', null);
      expect(kept(null), isNotNull);
      expect(kept(), isNull);

      await reopen(patientId: null);
      expect(state(null).hasDraft, isTrue);
      expect(state(null).spoken.name, 'Meera Nair');
      // Nothing is asked before the file is chosen.
      expect(state(null).questions, isEmpty);
      final id = session(null).sessionId;

      // The dentist picks the file: the copy moves with the dictation.
      await open();
      final handoff = await session(null).handOff();
      await session().take(handoff!);
      await flush();
      expect(kept(null), isNull);
      expect(kept()!.sessionId, id);
      expect(kept()!.dictatedAt, testNow);
      expect(state().restoredFrom, testNow);

      await reopen();
      expect(session().sessionId, id);
      expect(state().hasDraft, isTrue);
    },
  );

  test('each patient keeps their own', () async {
    await env.repos.patients.upsert(
      testCtx,
      testPatient(
        id: 'patient-two',
        firstName: 'Kiran',
        patientNumber: await env.repos.clinics.nextPatientNumber(testCtx),
      ),
    );
    await open();
    await dictate('pain lower left back tooth');
    await open('patient-two');
    expect(state('patient-two').isEmpty, isTrue);

    await reopen(patientId: 'patient-two');
    expect(state('patient-two').isEmpty, isTrue);
    await open();
    expect(state().hasDraft, isTrue);
  });

  test('the microphone waits for what was kept', () async {
    await open();
    await dictate('pain lower left back tooth');
    await flush();
    env = env.restart();
    env.container.listen(dantaiSessionProvider(testPatientId), (_, _) {});
    env.backend.heard.add('no allergies');
    env.backend.drafts.add(_draft);
    // Tapped at once, before the copy has been read.
    await session().start();
    expect(state().transcript, ['pain lower left back tooth']);
    env.microphone.speak(sentence());
    await flush();
    await session().stop();
    expect(state().transcript, ['pain lower left back tooth', 'no allergies']);
  });

  test('a phone that cannot keep it still dictates', () async {
    await env.close();
    env = await DantaiTestEnv.open(store: _BrokenStore());
    env.backend.drafts.add(_draft);
    await open();
    await dictate('pain lower left back tooth');
    expect(state().hasDraft, isTrue);
    await session().discard();
    expect(state().isEmpty, isTrue);
  });
}

class _BrokenStore extends MemoryDictationStore {
  @override
  Future<KeptDictation?> read(String clinicId, String? patientId) =>
      throw StateError('no store');

  @override
  Future<void> write(String clinicId, KeptDictation dictation) =>
      throw StateError('no store');

  @override
  Future<void> delete(String clinicId, String? patientId) =>
      throw StateError('no store');
}
