import 'dart:async';

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/app_shell.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_settings.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_strings.dart';
import 'package:ampdent_mobile/features/app_lock/phone_auth.dart';
import 'package:ampdent_mobile/features/app_lock/pin_code.dart';
import 'package:ampdent_mobile/features/app_lock/pin_entry.dart';
import 'package:ampdent_mobile/features/dantai/dantai_providers.dart';
import 'package:ampdent_mobile/features/dantai/dantai_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../dantai/dantai_test_env.dart'
    show FakeBackend, FakeMicrophone, sentence;
import 'app_lock_test_support.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

String? _pinMessage(WidgetTester tester) =>
    tester.any(find.byKey(pinMessageKey))
    ? tester.widget<Text>(find.byKey(pinMessageKey)).data
    : null;

void main() {
  late LockTestEnv env;

  tearDown(() => env.close());

  testWidgets('an app that starts locked shows the lock screen and nothing '
      'of the page underneath', (tester) async {
    env = await LockTestEnv.open(pin: testPin);
    await env.app.pumpApp(tester);

    expect(lockScreen, findsOneWidget);
    expect(find.text(AppLockStrings.enterPin), findsOneWidget);
    // The app is mounted underneath, and not drawn.
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationBar, skipOffstage: false), findsOneWidget);
    // With fingerprint off there is no button for it and the phone is not
    // asked.
    expect(_key('lock-biometric'), findsNothing);
    expect(env.phone.biometricAsked, isEmpty);

    await enterPin(tester, otherPin);
    expect(lockScreen, findsOneWidget);
    expect(_pinMessage(tester), AppLockStrings.wrongPin(4));

    await enterPin(tester, testPin);
    expect(lockScreen, findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(env.app.location, '/today');
  });

  testWidgets('with the lock off the app opens as before', (tester) async {
    env = await LockTestEnv.open();
    await env.app.pumpApp(tester);
    expect(lockScreen, findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    await leaveApp(tester);
    env.advance(const Duration(days: 1));
    await returnToApp(tester);
    expect(lockScreen, findsNothing);
  });

  testWidgets('away for the chosen time locks; a half-filled form is still '
      'there after the PIN', (tester) async {
    env = await LockTestEnv.open(pin: testPin);
    await env.app.pumpApp(tester);
    await enterPin(tester, testPin);
    await env.app.go(tester, '/patients/new');
    await tester.enterText(find.byType(EditableText).first, 'Half typed');
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);

    // WhatsApp, the camera or a short screen-off: back within the time.
    await leaveApp(tester);
    env.advance(const Duration(minutes: 4));
    await returnToApp(tester);
    expect(lockScreen, findsNothing);

    await leaveApp(tester);
    env.advance(const Duration(minutes: 5));
    await returnToApp(tester);
    expect(lockScreen, findsOneWidget);
    expect(find.text('Half typed'), findsNothing);
    expect(
      tester.testTextInput.isVisible,
      isFalse,
      reason: 'the keyboard of the page underneath is put away',
    );

    await enterPin(tester, testPin);
    expect(lockScreen, findsNothing);
    expect(env.app.location, '/patients/new');
    expect(find.text('Half typed'), findsOneWidget);
  });

  testWidgets('a system dialog over the app is not being away', (tester) async {
    env = await LockTestEnv.open(
      pin: testPin,
      timeout: AppLockTimeout.oneMinute,
    );
    await env.app.pumpApp(tester);
    await enterPin(tester, testPin);
    // A permission question, the notification shade, the fingerprint
    // prompt: the app is `inactive`, never `hidden`.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    env.advance(const Duration(hours: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(lockScreen, findsNothing);
  });

  testWidgets('the back button does nothing while locked', (tester) async {
    env = await LockTestEnv.open(pin: testPin);
    await env.app.pumpApp(tester);
    await enterPin(tester, testPin);
    await env.app.go(tester, '/settings');
    unawaited(env.app.router.push('/settings/about'));
    await settle(tester);
    expect(env.app.location, '/settings/about');

    env.lock.lockNow();
    await settle(tester);
    expect(lockScreen, findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await settle(tester);
    expect(lockScreen, findsOneWidget);
    expect(env.app.location, '/settings/about', reason: 'nothing was popped');

    await enterPin(tester, testPin);
    expect(env.app.location, '/settings/about', reason: 'nothing was popped');

    // Unlocked, the same button goes back as usual.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(env.app.location, '/settings');
  });

  testWidgets('the back gesture of newer Android does nothing while '
      'locked', (tester) async {
    env = await LockTestEnv.open(pin: testPin);
    await env.app.pumpApp(tester);
    await enterPin(tester, testPin);

    /// The gesture as Android 14 and later report it: started at the left
    /// edge, then committed.
    Future<void> gesture() async {
      for (final call in const [
        MethodCall('startBackGesture', {
          'touchOffset': [4.0, 400.0],
          'progress': 0.0,
          'swipeEdge': 0,
        }),
        MethodCall('commitBackGesture'),
      ]) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.backGesture.name,
          const StandardMethodCodec().encodeMethodCall(call),
          (_) {},
        );
      }
      await settle(tester, frames: 10);
    }

    // The new-appointment form is a page that takes its transition from the
    // theme, the kind that would follow the gesture by itself.
    await env.app.go(tester, '/schedule');
    unawaited(env.app.router.push('/schedule/new'));
    await settle(tester, frames: 10);
    expect(env.app.location, '/schedule/new');

    env.lock.lockNow();
    await settle(tester);
    await gesture();
    // Checked while still locked: a page popped under the lock screen
    // would already be gone from the router.
    expect(env.app.location, '/schedule/new', reason: 'nothing was popped');
    expect(lockScreen, findsOneWidget);
    await enterPin(tester, testPin);
    expect(env.app.location, '/schedule/new');

    // Unlocked, the same gesture goes back as usual.
    await gesture();
    expect(env.app.location, '/schedule');
  });

  testWidgets('a snack bar of the page underneath is not shown on the lock '
      'screen', (tester) async {
    env = await LockTestEnv.open(pin: testPin);
    await env.app.pumpApp(tester);
    await enterPin(tester, testPin);
    rootScaffoldMessengerKey.currentState!.showSnackBar(
      const SnackBar(
        content: Text('Saved for the patient'),
        duration: Duration(minutes: 1),
      ),
    );
    await settle(tester);
    expect(find.text('Saved for the patient'), findsOneWidget);
    env.lock.lockNow();
    await settle(tester);
    expect(lockScreen, findsOneWidget);
    expect(find.text('Saved for the patient'), findsNothing);
  });

  testWidgets('a dictation carries on behind the lock screen and is there '
      'after the PIN', (tester) async {
    final microphone = FakeMicrophone();
    final backend = FakeBackend()
      ..heard.addAll(['pain in the lower right molar', 'for three days'])
      ..drafts.add(
        const DraftResult(draft: CaseDraft(note: {'chiefComplaint': 'Pain'})),
      );
    env = await LockTestEnv.open(
      pin: testPin,
      withPatient: true,
      overrides: [
        dantaiBackendProvider.overrideWithValue(backend),
        microphoneProvider.overrideWithValue(microphone),
        dantaiStatusProvider.overrideWith((ref) async => null),
      ],
    );
    await env.app.pumpApp(tester);
    await enterPin(tester, testPin);
    await env.app.go(tester, '/patients/$testPatientId/dantai');
    await _tap(tester, 'dantai-mic');
    microphone.speak(sentence());
    await settle(tester);
    expect(
      find.textContaining('pain in the lower right molar'),
      findsOneWidget,
    );

    // The phone's screen turns off and the dentist keeps dictating for
    // longer than the lock's time.
    await leaveApp(tester);
    env.advance(const Duration(minutes: 6));
    await returnToApp(tester);
    expect(lockScreen, findsOneWidget);
    expect(find.textContaining('pain in the lower right molar'), findsNothing);

    // Locked: the microphone is still on, and what is said is still heard.
    DantaiSessionState session() =>
        env.container.read(dantaiSessionProvider(testPatientId));
    expect(microphone.isOn, isTrue);
    expect(microphone.stops, 0);
    expect(session().phase, DantaiPhase.listening);
    microphone.speak(sentence());
    await settle(tester);
    expect(session().transcript, [
      'pain in the lower right molar',
      'for three days',
    ]);

    await enterPin(tester, testPin);
    expect(lockScreen, findsNothing);
    expect(env.app.location, '/patients/$testPatientId/dantai');
    expect(find.textContaining('for three days'), findsOneWidget);
    expect(session().phase, DantaiPhase.listening);

    // The dentist stops it as usual and gets the draft.
    await _tap(tester, 'dantai-mic');
    expect(microphone.stops, 1);
    expect(session().hasDraft, isTrue);
    expect(backend.requests.single.transcript, session().transcriptText);
  });

  testWidgets('a draft waiting for review is still there after the '
      'PIN', (tester) async {
    final microphone = FakeMicrophone();
    final backend = FakeBackend()
      ..heard.add('pain in the lower right molar')
      ..drafts.add(
        const DraftResult(draft: CaseDraft(note: {'chiefComplaint': 'Pain'})),
      );
    env = await LockTestEnv.open(
      pin: testPin,
      withPatient: true,
      overrides: [
        dantaiBackendProvider.overrideWithValue(backend),
        microphoneProvider.overrideWithValue(microphone),
        dantaiStatusProvider.overrideWith((ref) async => null),
      ],
    );
    await env.app.pumpApp(tester);
    await enterPin(tester, testPin);
    await env.app.go(tester, '/patients/$testPatientId/dantai');
    await _tap(tester, 'dantai-mic');
    microphone.speak(sentence());
    await settle(tester);
    await _tap(tester, 'dantai-mic');
    expect(_key('dantai-review'), findsOneWidget);

    await leaveApp(tester);
    env.advance(const Duration(hours: 2));
    await returnToApp(tester);
    expect(lockScreen, findsOneWidget);
    await enterPin(tester, testPin);

    final session = env.container.read(dantaiSessionProvider(testPatientId));
    expect(session.hasDraft, isTrue);
    expect(session.draft.note, {'chiefComplaint': 'Pain'});
    expect(_key('dantai-review'), findsOneWidget);
  });

  testWidgets('five wrong PINs turn the keypad off until the wait is '
      'over', (tester) async {
    env = await LockTestEnv.open(pin: testPin);
    await env.app.pumpApp(tester);
    for (var left = 4; left >= 1; left--) {
      await enterPin(tester, otherPin);
      expect(_pinMessage(tester), AppLockStrings.wrongPin(left));
    }
    await enterPin(tester, otherPin);
    expect(
      _pinMessage(tester),
      AppLockStrings.tryAgainIn(const Duration(seconds: 30)),
    );

    // The right PIN is not taken while the wait runs.
    await enterPin(tester, testPin);
    expect(lockScreen, findsOneWidget);
    expect(env.state.settings.failedAttempts, 5);

    env.advance(const Duration(seconds: 12));
    await tester.pump(const Duration(seconds: 1));
    expect(
      _pinMessage(tester),
      AppLockStrings.tryAgainIn(const Duration(seconds: 18)),
    );

    env.advance(const Duration(seconds: 18));
    await tester.pump(const Duration(seconds: 1));
    expect(_pinMessage(tester), isNot(contains('Try again')));
    await enterPin(tester, testPin);
    expect(lockScreen, findsNothing);
  });

  // Also on a phone whose uptime cannot be read: with the keypad off nobody
  // can enter a PIN, so the countdown itself must start the wait again.
  for (final uptime in [lockTestUptime, null]) {
    testWidgets('a wait runs down on screen when the phone clock is set back '
        '(uptime $uptime)', (tester) async {
      env = await LockTestEnv.open(
        pin: testPin,
        wrongPins: 5,
        lastFailure: LockMoment(lockTestStart, uptime: uptime),
        uptime: uptime,
      );
      await env.app.pumpApp(tester);
      env.setPhoneClock(const Duration(days: -2));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(
        _pinMessage(tester),
        AppLockStrings.tryAgainIn(const Duration(seconds: 30)),
      );
      env.advance(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 1));
      await enterPin(tester, testPin);
      expect(lockScreen, findsNothing);
    });
  }

  group('fingerprint or face', () {
    testWidgets('opens the app without the PIN', (tester) async {
      env = await LockTestEnv.open(pin: testPin, biometric: true);
      await env.app.pumpApp(tester);
      expect(env.phone.biometricAsked, [AppLockStrings.unlockReason]);
      expect(lockScreen, findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    testWidgets('is asked for once by itself, then only by the button; the '
        'PIN always works', (tester) async {
      env = await LockTestEnv.open(pin: testPin, biometric: true);
      env.phone.biometricAnswer = PhoneAuthResult.notPassed;
      await env.app.pumpApp(tester);
      expect(lockScreen, findsOneWidget);
      expect(env.phone.biometricAsked, hasLength(1));

      // The phone's prompt closing makes the app `resumed` again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(env.phone.biometricAsked, hasLength(1));

      await _tap(tester, 'lock-biometric');
      expect(env.phone.biometricAsked, hasLength(2));
      expect(lockScreen, findsOneWidget);

      await enterPin(tester, testPin);
      expect(lockScreen, findsNothing);
    });

    testWidgets('says so when the phone cannot ask', (tester) async {
      env = await LockTestEnv.open(pin: testPin, biometric: true);
      env.phone.biometricAnswer = PhoneAuthResult.unavailable;
      await env.app.pumpApp(tester);
      expect(find.text(AppLockStrings.biometricUnavailable), findsOneWidget);
      await enterPin(tester, testPin);
      expect(lockScreen, findsNothing);
    });
  });

  group('Forgot PIN', () {
    testWidgets("resets the PIN with the phone's screen lock", (tester) async {
      env = await LockTestEnv.open(pin: testPin, withPatient: true);
      await env.app.pumpApp(tester);
      await _tap(tester, 'lock-forgot');
      expect(find.text(AppLockStrings.resetBody), findsOneWidget);

      // Back to the PIN, and in again.
      await _tap(tester, 'lock-reset-back');
      expect(find.text(AppLockStrings.enterPin), findsOneWidget);
      await _tap(tester, 'lock-forgot');

      // A phone with no screen lock has nothing to confirm with.
      env.phone.screenLockAnswer = PhoneAuthResult.notSetUp;
      await _tap(tester, 'lock-reset');
      expect(find.text(AppLockStrings.noScreenLock), findsOneWidget);
      expect(lockScreen, findsOneWidget);

      // Cancelled on the phone: still locked, nothing said.
      env.phone.screenLockAnswer = PhoneAuthResult.notPassed;
      await _tap(tester, 'lock-reset');
      expect(_key('lock-reset-message'), findsNothing);
      expect(lockScreen, findsOneWidget);

      env.phone.screenLockAnswer = PhoneAuthResult.passed;
      await _tap(tester, 'lock-reset');
      expect(find.text(AppLockStrings.chooseNewPin), findsOneWidget);

      await enterPin(tester, '1234');
      expect(_pinMessage(tester), AppLockStrings.problem(PinProblem.tooEasy));
      await enterPin(tester, '9731');
      expect(find.text(AppLockStrings.repeatPin), findsOneWidget);
      await enterPin(tester, '9732');
      expect(_pinMessage(tester), AppLockStrings.pinsDiffer);
      expect(find.text(AppLockStrings.chooseNewPin), findsOneWidget);
      expect(lockScreen, findsOneWidget);

      await enterPin(tester, '9731');
      await enterPin(tester, '9731');
      expect(lockScreen, findsNothing);
      expect(await env.app.repos.patients.getById(testPatientId), isNotNull);

      env.lock.lockNow();
      await settle(tester);
      await enterPin(tester, testPin);
      expect(lockScreen, findsOneWidget, reason: 'the old PIN is gone');
      await enterPin(tester, '9731');
      expect(lockScreen, findsNothing);
    });

    testWidgets("survives a screen-lock check that is a page of the phone's "
        'own, whether it answers before or after the app is back', (
      tester,
    ) async {
      env = await LockTestEnv.open(pin: testPin);
      await env.app.pumpApp(tester);
      for (final answersFirst in [true, false]) {
        await _tap(tester, 'lock-forgot');
        final prompt = env.phone.screenLockPrompt =
            Completer<PhoneAuthResult>();
        await _tap(tester, 'lock-reset');
        await leaveApp(tester);
        if (answersFirst) {
          prompt.complete(PhoneAuthResult.passed);
          await tester.pump();
          await returnToApp(tester);
        } else {
          await returnToApp(tester);
          prompt.complete(PhoneAuthResult.passed);
          await settle(tester);
        }
        expect(
          find.text(AppLockStrings.chooseNewPin),
          findsOneWidget,
          reason: 'answered ${answersFirst ? 'before' : 'after'} coming back',
        );
        // Leaving now, with no new PIN chosen, does start again.
        await leaveApp(tester);
        await returnToApp(tester);
        expect(find.text(AppLockStrings.chooseNewPin), findsNothing);
        expect(lockScreen, findsOneWidget);
        await _tap(tester, 'lock-reset-back');
      }
    });

    testWidgets('is where a phone that lost the PIN lands', (tester) async {
      env = await LockTestEnv.open(pin: testPin);
      env.vault.values.clear();
      await env.app.pumpApp(tester);
      await enterPin(tester, testPin);
      expect(find.text(AppLockStrings.pinLost), findsOneWidget);
      expect(_key('lock-reset-back'), findsNothing);
      await _tap(tester, 'lock-reset');
      await enterPin(tester, '9731');
      await enterPin(tester, '9731');
      expect(lockScreen, findsNothing);
    });
  });

  testWidgets('the lock screen fits a small phone', (tester) async {
    env = await LockTestEnv.open(pin: testPin, biometric: true);
    env.phone.biometricAnswer = PhoneAuthResult.notPassed;
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(env.app.app());
    await settle(tester);
    expect(tester.takeException(), isNull);
    await enterPin(tester, testPin);
    expect(lockScreen, findsNothing);
  });
}
