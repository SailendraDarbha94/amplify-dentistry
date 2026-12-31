/// The signal that the microphone turned itself off: when the session
/// gives it, and what the phone is asked to do.
library;

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dantai_session.dart';
import 'package:ampdent_mobile/features/dantai/listening_signal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dantai_test_env.dart';

void main() {
  group('the session', () {
    late DantaiTestEnv env;
    late DantaiSessionNotifier session;

    DantaiSessionState state() =>
        env.container.read(dantaiSessionProvider(testPatientId));

    setUp(() async {
      env = await DantaiTestEnv.open();
      env.container.listen(dantaiSessionProvider(testPatientId), (_, _) {});
      session = env.container.read(
        dantaiSessionProvider(testPatientId).notifier,
      );
      env.backend.drafts.add(
        const DraftResult(draft: CaseDraft(note: {'chiefComplaint': 'x'})),
      );
    });

    tearDown(() => env.close());

    test('says so when a long pause turns the microphone off', () async {
      env.backend.heard.add('swelling on the right side');
      await session.start();
      env.microphone.speak([...sentence(), pcm(5000, speech: false)]);
      await flush(30);
      expect(env.microphone.isOn, isFalse);
      expect(env.signal.stops, 1);
      // What was said is still drafted.
      expect(state().hasDraft, isTrue);
    });

    test('says so when nothing at all was heard', () async {
      await session.start();
      // Longer than the wait for a first word.
      env.microphone.speak([pcm(20000, speech: false)]);
      await flush(30);
      expect(env.microphone.isOn, isFalse);
      expect(state().nothingHeard, isTrue);
      expect(env.signal.stops, 1);
    });

    test('says so when the microphone is taken away', () async {
      env.backend.heard.add('pain in thirty six');
      await session.start();
      env.microphone.speak(sentence());
      await flush();
      // A phone call: the stream ends without the dentist's tap.
      await env.microphone.stop();
      await flush();
      expect(state().phase, DantaiPhase.idle);
      expect(env.signal.stops, 1);
      expect(state().hasDraft, isTrue);
    });

    test('says so when a lost connection stops the dictation', () async {
      env.backend.failNextClip = const DantaiException(DantaiFailure.offline);
      await session.start();
      env.microphone.speak(sentence());
      await flush();
      expect(state().failure, DantaiFailure.offline);
      expect(env.microphone.isOn, isFalse);
      expect(env.signal.stops, 1);
    });

    test('is silent when the dentist taps stop', () async {
      env.backend.heard.add('pain in thirty six');
      await session.start();
      env.microphone.speak(sentence());
      await flush();
      await session.stop();
      expect(state().hasDraft, isTrue);
      expect(env.signal.stops, 0);
    });

    test('is silent when a request fails after the dentist stopped', () async {
      env.backend.heard.add('pain in thirty six');
      env.backend.failNextDraft = const DantaiException(DantaiFailure.busy);
      await session.start();
      env.microphone.speak(sentence());
      await flush();
      await session.stop();
      expect(state().failure, DantaiFailure.busy);
      expect(env.signal.stops, 0);
    });

    test('is silent when the dictation is thrown away', () async {
      await session.start();
      env.microphone.speak(sentence());
      await flush();
      await session.discard();
      await flush();
      expect(env.microphone.isOn, isFalse);
      expect(env.signal.stops, 0);
    });

    test('is given once for one stop', () async {
      env.backend.heard.add('swelling');
      await session.start();
      env.microphone.speak([...sentence(), pcm(5000, speech: false)]);
      // More silence arrives while the stop is under way.
      env.microphone.speak([pcm(6000, speech: false)]);
      await flush(30);
      expect(env.signal.stops, 1);
    });
  });

  group('the phone', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<String> native;
    late List<String> haptics;

    setUp(() {
      native = [];
      haptics = [];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add('${call.arguments}');
        }
        return null;
      });
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(listeningSignalChannel, null);
    });

    void answerNative({PlatformException? error}) {
      messenger.setMockMethodCallHandler(listeningSignalChannel, (call) async {
        native.add(call.method);
        if (error != null) throw error;
        return null;
      });
    }

    test('Android plays the native tone and vibration', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      answerNative();
      await const PlatformListeningSignal().stopped();
      expect(native, ['stopped']);
      expect(haptics, isEmpty);
    });

    test('Android without the native side falls back to the tick', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await const PlatformListeningSignal().stopped();
      expect(haptics, hasLength(1));
    });

    test('a native failure falls back and is never thrown', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      answerNative(error: PlatformException(code: 'failed'));
      await const PlatformListeningSignal().stopped();
      expect(native, ['stopped']);
      expect(haptics, hasLength(1));
    });

    test('an iPhone vibrates and asks nothing of the Android side', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      answerNative();
      await const PlatformListeningSignal().stopped();
      expect(native, isEmpty);
      expect(haptics, hasLength(1));
    });
  });
}
