/// Settings > App lock on a 360 x 800 phone: turning the lock on and off,
/// changing the PIN, the fingerprint switch, the time away and Lock now.
library;

import 'package:ampdent_mobile/features/app_lock/app_lock_controller.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_settings.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_store.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_strings.dart';
import 'package:ampdent_mobile/features/app_lock/phone_auth.dart';
import 'package:ampdent_mobile/features/app_lock/pin_code.dart';
import 'package:ampdent_mobile/features/app_lock/pin_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_lock_test_support.dart';

void main() {
  late LockTestEnv env;

  tearDown(() => env.close());

  /// The text under the PIN dots.
  String? message(WidgetTester tester) {
    final found = find.byKey(pinMessageKey);
    return found.evaluate().isEmpty ? null : tester.widget<Text>(found).data;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(ValueKey(key));
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await settle(tester);
  }

  /// Opens the app, past the lock screen when the lock is on, at Settings >
  /// App lock.
  Future<void> openPage(WidgetTester tester) async {
    await env.app.pumpApp(tester);
    if (env.state.locked) await enterPin(tester, testPin);
    await env.app.go(tester, '/settings/app-lock');
  }

  group('with the lock off', () {
    testWidgets('Settings says that the lock is off and opens its page', (
      tester,
    ) async {
      env = await LockTestEnv.open();
      await env.app.pumpApp(tester);
      await env.app.go(tester, '/settings');
      expect(
        find.text(AppLockStrings.summary(enabled: false, biometric: false)),
        findsOneWidget,
      );
      await tap(tester, 'settings-/settings/app-lock');
      expect(env.app.location, '/settings/app-lock');
      expect(find.text(AppLockStrings.intro), findsOneWidget);
      expect(find.text(AppLockStrings.forgotNote), findsOneWidget);
      expect(find.byKey(const ValueKey('app-lock-turn-off')), findsNothing);
    });

    testWidgets('an easy PIN and a mistyped repeat are refused, then the '
        'lock turns on and the app stays open', (tester) async {
      env = await LockTestEnv.open();
      await openPage(tester);
      await tap(tester, 'app-lock-turn-on');
      expect(find.text(AppLockStrings.choosePin), findsOneWidget);

      await enterPin(tester, '1234');
      expect(message(tester), AppLockStrings.problem(PinProblem.tooEasy));
      expect(find.text(AppLockStrings.choosePin), findsOneWidget);

      await enterPin(tester, testPin);
      expect(find.text(AppLockStrings.repeatPin), findsOneWidget);
      await enterPin(tester, otherPin);
      expect(message(tester), AppLockStrings.pinsDiffer);
      expect(env.state.enabled, isFalse);
      expect(env.vault.values, isNot(contains(appLockPinVaultKey)));

      await enterPin(tester, testPin);
      await enterPin(tester, testPin);
      expect(env.state.enabled, isTrue);
      expect(env.state.locked, isFalse, reason: 'the dentist is at the phone');
      expect(lockScreen, findsNothing);
      expect(env.app.location, '/settings/app-lock');
      expect(find.text(AppLockStrings.turnedOn), findsOneWidget);
      expect(find.byKey(const ValueKey('app-lock-turn-off')), findsOneWidget);
      expect((await env.stored()).enabled, isTrue);
      expect(env.vault.values[appLockPinVaultKey], isNot(contains(testPin)));
      expect(await env.lock.checkPin(testPin), PinCheck.right);
    });

    testWidgets('a phone with no screen lock of its own is told to set one '
        'first', (tester) async {
      env = await LockTestEnv.open();
      env.phone.screenLockSet = false;
      await openPage(tester);
      await tap(tester, 'app-lock-turn-on');
      expect(env.app.location, '/settings/app-lock');
      expect(find.text(AppLockStrings.needsScreenLock), findsOneWidget);

      // Also when the PIN page is reached anyway (once the message, which
      // would lie over the keypad, has gone).
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(find.text(AppLockStrings.needsScreenLock), findsNothing);
      await env.app.go(tester, '/settings/app-lock/pin/on');
      await enterPin(tester, testPin);
      await enterPin(tester, testPin);
      expect(message(tester), AppLockStrings.needsScreenLock);
      expect(env.state.enabled, isFalse);
      expect(env.vault.values, isNot(contains(appLockPinVaultKey)));

      // With a screen lock the same button opens the PIN page.
      env.phone.screenLockSet = true;
      await env.app.go(tester, '/settings/app-lock');
      await tap(tester, 'app-lock-turn-on');
      expect(env.app.location, '/settings/app-lock/pin/on');
    });

    testWidgets('a PIN that the phone cannot store leaves the lock off', (
      tester,
    ) async {
      env = await LockTestEnv.open();
      await openPage(tester);
      await tap(tester, 'app-lock-turn-on');
      env.vault.failWrites = true;
      await enterPin(tester, testPin);
      await enterPin(tester, testPin);
      expect(message(tester), AppLockStrings.pinNotSaved);
      expect(env.state.enabled, isFalse);
      expect(env.app.location, '/settings/app-lock/pin/on');
    });

    testWidgets('the address of another PIN page still only turns the lock '
        'on', (tester) async {
      env = await LockTestEnv.open();
      await env.app.pumpApp(tester);
      await env.app.go(tester, '/settings/app-lock/pin/off');
      expect(find.text(AppLockStrings.choosePin), findsOneWidget);
    });
  });

  group('with the lock on', () {
    testWidgets('Settings says how the app unlocks', (tester) async {
      env = await LockTestEnv.open(pin: testPin, biometric: true);
      env.phone.biometricAnswer = PhoneAuthResult.notPassed;
      await env.app.pumpApp(tester);
      await enterPin(tester, testPin);
      await env.app.go(tester, '/settings');
      expect(
        find.text(AppLockStrings.summary(enabled: true, biometric: true)),
        findsOneWidget,
      );
    });

    testWidgets('a phone that has lost its screen lock is warned about', (
      tester,
    ) async {
      env = await LockTestEnv.open(pin: testPin);
      await openPage(tester);
      expect(find.byKey(const ValueKey('app-lock-warning')), findsNothing);

      env.phone.screenLockSet = false;
      await env.app.go(tester, '/settings');
      await env.app.go(tester, '/settings/app-lock');
      expect(find.text(AppLockStrings.noScreenLockNow), findsOneWidget);
    });

    testWidgets('the PIN changes only after the current one', (tester) async {
      env = await LockTestEnv.open(pin: testPin);
      await openPage(tester);
      await tap(tester, 'app-lock-change-pin');
      expect(find.text(AppLockStrings.enterCurrentPin), findsOneWidget);

      await enterPin(tester, otherPin);
      expect(message(tester), AppLockStrings.wrongPin(freeWrongPins));
      expect(find.text(AppLockStrings.enterCurrentPin), findsOneWidget);

      await enterPin(tester, testPin);
      expect(find.text(AppLockStrings.chooseNewPin), findsOneWidget);
      await enterPin(tester, otherPin);
      await enterPin(tester, otherPin);
      expect(env.app.location, '/settings/app-lock');
      expect(find.text(AppLockStrings.pinChanged), findsOneWidget);
      expect(await env.lock.checkPin(otherPin), PinCheck.right);
      expect(await env.lock.checkPin(testPin), PinCheck.wrong);
      expect(await env.audited(), contains(AppLockStrings.auditPinChanged));
    });

    testWidgets('the address that turns the lock on asks for the current '
        'PIN instead', (tester) async {
      env = await LockTestEnv.open(pin: testPin);
      await env.app.pumpApp(tester);
      await enterPin(tester, testPin);
      await env.app.go(tester, '/settings/app-lock/pin/on');
      expect(find.text(AppLockStrings.enterCurrentPin), findsOneWidget);
      expect(find.text(AppLockStrings.choosePin), findsNothing);
    });

    testWidgets('fingerprint or face is allowed once the phone has '
        'confirmed one', (tester) async {
      env = await LockTestEnv.open(pin: testPin);
      await openPage(tester);
      expect(find.text(AppLockStrings.biometricHint), findsOneWidget);

      env.phone.biometricAnswer = PhoneAuthResult.notPassed;
      await tap(tester, 'app-lock-biometric');
      expect(env.phone.biometricAsked, [AppLockStrings.enableBiometricReason]);
      expect(env.state.settings.biometric, isFalse);
      expect(find.text(AppLockStrings.biometricNotConfirmed), findsOneWidget);

      env.phone.biometricAnswer = PhoneAuthResult.passed;
      await tap(tester, 'app-lock-biometric');
      expect(env.state.settings.biometric, isTrue);
      expect((await env.stored()).biometric, isTrue);

      // Off again needs no prompt.
      await tap(tester, 'app-lock-biometric');
      expect(env.phone.biometricAsked, hasLength(2));
      expect(env.state.settings.biometric, isFalse);
    });

    testWidgets('a phone with no fingerprint or face cannot switch it on', (
      tester,
    ) async {
      env = await LockTestEnv.open(pin: testPin);
      env.phone.enrolled = false;
      await openPage(tester);
      expect(find.text(AppLockStrings.biometricNotSetUp), findsOneWidget);
      final tile = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('app-lock-biometric')),
      );
      expect(tile.onChanged, isNull);
      expect(tile.value, isFalse);
    });

    testWidgets('the time away is chosen and kept', (tester) async {
      env = await LockTestEnv.open(pin: testPin);
      await openPage(tester);
      for (final timeout in AppLockTimeout.values) {
        expect(find.text(AppLockStrings.timeoutLabel(timeout)), findsOneWidget);
      }
      await tap(tester, 'app-lock-timeout-oneMinute');
      expect(env.state.settings.timeout, AppLockTimeout.oneMinute);
      expect((await env.stored()).timeout, AppLockTimeout.oneMinute);

      // It is the time that now locks.
      await leaveApp(tester);
      env.advance(const Duration(seconds: 61));
      await returnToApp(tester);
      expect(lockScreen, findsOneWidget);
    });

    testWidgets('Lock now locks at once', (tester) async {
      env = await LockTestEnv.open(pin: testPin);
      await openPage(tester);
      await tap(tester, 'app-lock-now');
      expect(lockScreen, findsOneWidget);
      await enterPin(tester, testPin);
      expect(lockScreen, findsNothing);
      expect(env.app.location, '/settings/app-lock');
    });

    testWidgets('only the PIN turns the lock off', (tester) async {
      env = await LockTestEnv.open(pin: testPin);
      await openPage(tester);
      await tap(tester, 'app-lock-turn-off');
      expect(find.text(AppLockStrings.enterPinToTurnOff), findsOneWidget);

      await enterPin(tester, otherPin);
      expect(message(tester), AppLockStrings.wrongPin(freeWrongPins));
      expect(env.state.enabled, isTrue);

      await enterPin(tester, testPin);
      expect(env.state.enabled, isFalse);
      expect(env.app.location, '/settings/app-lock');
      expect(find.text(AppLockStrings.turnedOff), findsOneWidget);
      expect(find.byKey(const ValueKey('app-lock-turn-on')), findsOneWidget);
      expect((await env.stored()).enabled, isFalse);
      expect(env.vault.values, isNot(contains(appLockPinVaultKey)));
    });

    testWidgets('a PIN the phone no longer holds is not asked for here', (
      tester,
    ) async {
      env = await LockTestEnv.open(pin: testPin);
      await openPage(tester);
      env.vault.values.remove(appLockPinVaultKey);
      await tap(tester, 'app-lock-turn-off');
      await enterPin(tester, testPin);
      expect(find.byKey(const ValueKey('pin-notice')), findsOneWidget);
      expect(find.text(AppLockStrings.pinLostHere), findsOneWidget);
      expect(env.state.enabled, isTrue);
    });
  });
}
