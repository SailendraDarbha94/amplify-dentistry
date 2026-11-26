import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dantai_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dantai_test_env.dart';

void main() {
  late DantaiTestEnv env;
  late DantaiSessionNotifier session;

  DantaiSessionState state() =>
      env.container.read(dantaiSessionProvider(testPatientId));

  Future<void> open({bool withBackend = true}) async {
    env = await DantaiTestEnv.open(withBackend: withBackend);
    // Keep the provider alive as a page would.
    env.container.listen(dantaiSessionProvider(testPatientId), (_, _) {});
    session = env.container.read(dantaiSessionProvider(testPatientId).notifier);
  }

  tearDown(() => env.close());

  test('a dictation is transcribed clip by clip and drafted on stop', () async {
    await open();
    env.backend.heard.addAll([
      'pain lower left back tooth',
      'since three days',
    ]);
    env.backend.drafts.add(
      const DraftResult(
        draft: CaseDraft(
          note: {'chiefComplaint': 'Pain in lower left back tooth for 3 days'},
        ),
        questions: [DraftQuestion(id: 'tooth', text: 'Which tooth?')],
      ),
    );

    await session.start();
    expect(state().phase, DantaiPhase.listening);
    expect(env.microphone.isOn, isTrue);

    env.microphone.speak(sentence());
    await flush();
    // The first sentence is on screen while the dentist is still talking.
    expect(state().transcript, ['pain lower left back tooth']);
    expect(env.backend.requests, isEmpty);

    // The second sentence is cut off by the stop button, not by a pause.
    env.microphone.speak([pcm(300, speech: false), pcm(900, speech: true)]);
    await flush();
    await session.stop();

    expect(env.microphone.isOn, isFalse);
    expect(state().phase, DantaiPhase.idle);
    expect(
      state().transcriptText,
      'pain lower left back tooth since three days',
    );
    expect(state().hasDraft, isTrue);
    expect(state().draft.note['chiefComplaint'], contains('3 days'));
    expect([for (final q in state().questions) q.id], ['tooth']);
    expect(state().drafts, 1);
    expect(state().speech, greaterThan(const Duration(seconds: 2)));

    // Clips: WAV, in order, under the service's limit, on one session.
    expect([for (final c in env.backend.clips) c.sequence], [0, 1]);
    for (final clip in env.backend.clips) {
      expect(String.fromCharCodes(clip.wav.sublist(0, 4)), 'RIFF');
      expect(clip.duration, lessThanOrEqualTo(SpeechClip.maxClipDuration));
      expect(clip.clinicId, testClinicId);
      expect(clip.sessionId, session.sessionId);
    }
    final request = env.backend.requests.single;
    expect(request.transcript, 'pain lower left back tooth since three days');
    expect(request.sessionId, session.sessionId);
    expect(request.drugNames, contains('Amoxicillin'));
  });

  test('the request describes the patient without naming her', () async {
    await open();
    await env.repos.clinical.recordMedicalHistory(
      testCtx,
      MedicalHistory(
        id: 'mh-1',
        clinicId: testClinicId,
        patientId: testPatientId,
        recordedAt: testNow,
        recordedBy: testDentistId,
        diabetes: true,
        allergies: const [AllergyEntry(substance: 'Penicillin')],
        medications: const ['Metformin 500 mg'],
        createdAt: testNow,
      ),
    );
    env.backend.heard.add('review visit');
    await session.start();
    env.microphone.speak(sentence());
    await flush();
    await session.stop();

    final sent = env.backend.requests.single.toJson();
    expect(sent['context'], {
      'ageYears': 36,
      'sex': 'female',
      'historyOnFile': true,
      'conditions': ['diabetes', 'allergies'],
      'allergies': ['Penicillin'],
      'medications': ['Metformin 500 mg'],
    });
    final text = sent.toString();
    for (final secret in ['Asha', 'Rao', '9876543210', testPatientId]) {
      expect(text, isNot(contains(secret)), reason: secret);
    }
  });

  test(
    'the app asks its own safety questions whatever the server says',
    () async {
      await open();
      env.backend.heard.add('amoxicillin five hundred three times a day');
      env.backend.drafts.add(
        const DraftResult(
          draft: CaseDraft(
            prescription: [
              DictatedRxLine(
                drug: 'Amoxicillin',
                strength: '500 mg',
                frequency: '1-1-1',
              ),
            ],
          ),
        ),
      );
      await session.start();
      env.microphone.speak(sentence());
      await flush();
      await session.stop();
      // No complaint, no history on file, a woman of 36, a drug without dose
      // or days: four questions, none of them from the server.
      expect(
        [for (final q in state().questions) q.id],
        ['chiefComplaint', 'allergies', 'pregnancy', 'rx:amoxicillin'],
      );

      session.skip('pregnancy');
      expect(
        [for (final q in state().questions) q.id],
        ['chiefComplaint', 'allergies', 'rx:amoxicillin'],
      );

      // The next draft is told what was skipped and does not ask it again.
      env.backend.heard.add('no allergies');
      await session.start();
      env.microphone.speak(sentence(ms: 600));
      await flush();
      await session.stop();
      expect(env.backend.requests.last.skippedQuestionIds, ['pregnancy']);
      expect([
        for (final q in state().questions) q.id,
      ], isNot(contains('pregnancy')));
      expect(state().drafts, 2);
    },
  );

  test('silence stops the microphone and drafts what was said', () async {
    await open();
    env.backend.heard.add('swelling on the right side');
    env.backend.drafts.add(
      const DraftResult(
        draft: CaseDraft(note: {'chiefComplaint': 'Swelling, right side'}),
      ),
    );
    await session.start();
    env.microphone.speak([...sentence(), pcm(5000, speech: false)]);
    await flush(30);
    expect(env.microphone.isOn, isFalse);
    expect(state().phase, DantaiPhase.idle);
    expect(state().hasDraft, isTrue);
  });

  test('a run in which nothing was said says so and drafts nothing', () async {
    await open();
    await session.start();
    env.microphone.speak([pcm(2000, speech: false)]);
    await flush();
    await session.stop();
    expect(state().nothingHeard, isTrue);
    expect(state().hasDraft, isFalse);
    expect(env.backend.clips, isEmpty);
    expect(env.backend.requests, isEmpty);
  });

  test('a clip the service returns no text for adds nothing', () async {
    await open();
    await session.start();
    env.microphone.speak(sentence()); // the backend has no text scripted
    await flush();
    await session.stop();
    expect(env.backend.clips, hasLength(1));
    expect(state().transcript, isEmpty);
    expect(state().nothingHeard, isTrue);
    expect(env.backend.requests, isEmpty);
  });

  test(
    'a lost connection keeps the dictation; retry sends it in order',
    () async {
      await open();
      env.backend.heard.addAll(['first sentence', 'second sentence']);
      env.backend.drafts.add(
        const DraftResult(draft: CaseDraft(note: {'chiefComplaint': 'x'})),
      );
      env.backend.failNextClip = const DantaiException(DantaiFailure.offline);

      await session.start();
      env.microphone.speak(sentence());
      await flush();
      // The failure turns the microphone off and keeps the clip.
      expect(state().failure, DantaiFailure.offline);
      expect(state().phase, DantaiPhase.idle);
      expect(env.microphone.isOn, isFalse);
      expect(state().transcript, isEmpty);

      await session.retry();
      expect(state().failure, isNull);
      expect(state().transcript, ['first sentence']);
      expect(state().hasDraft, isTrue);
      expect([for (final c in env.backend.clips) c.sequence], [0]);
    },
  );

  test(
    'a failed draft keeps the transcript; retry drafts without resending',
    () async {
      await open();
      env.backend.heard.add('pain in thirty six');
      env.backend.drafts.add(
        const DraftResult(
          draft: CaseDraft(note: {'chiefComplaint': 'Pain in 36'}),
        ),
      );
      env.backend.failNextDraft = const DantaiException(DantaiFailure.busy);

      await session.start();
      env.microphone.speak(sentence());
      await flush();
      await session.stop();
      expect(state().failure, DantaiFailure.busy);
      expect(state().transcript, ['pain in thirty six']);
      expect(state().hasDraft, isFalse);

      await session.retry();
      expect(state().failure, isNull);
      expect(state().hasDraft, isTrue);
      expect(env.backend.clips, hasLength(1));
      expect(env.backend.requests, hasLength(1));
    },
  );

  test(
    'the add-on switched off stops the dictation with that reason',
    () async {
      await open();
      env.backend.failNextClip = const DantaiException(
        DantaiFailure.notEnabled,
      );
      await session.start();
      env.microphone.speak(sentence());
      await flush();
      expect(state().failure, DantaiFailure.notEnabled);
      expect(env.microphone.isOn, isFalse);
    },
  );

  test('without microphone access nothing starts', () async {
    await open();
    env.microphone.permission = false;
    await session.start();
    expect(state().micDenied, isTrue);
    expect(state().phase, DantaiPhase.idle);
    expect(env.microphone.starts, 0);
  });

  test('without the clinic account nothing starts', () async {
    await open(withBackend: false);
    await session.start();
    expect(state().failure, DantaiFailure.notAllowed);
    expect(env.microphone.starts, 0);
  });

  test('discard leaves nothing and starts a new session', () async {
    await open();
    env.backend.heard.add('something');
    env.backend.drafts.add(
      const DraftResult(draft: CaseDraft(note: {'chiefComplaint': 'x'})),
    );
    await session.start();
    env.microphone.speak(sentence());
    await flush();
    await session.stop();
    final first = session.sessionId;
    expect(state().isEmpty, isFalse);

    await session.discard();
    expect(state().isEmpty, isTrue);
    expect(state().transcript, isEmpty);
    expect(state().draft.isEmpty, isTrue);
    expect(state().questions, isEmpty);
    expect(session.sessionId, isNot(first));
  });
}
