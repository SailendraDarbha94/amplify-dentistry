import 'dart:io';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:ampdent_mobile/core/local_store_wipe.dart';
import 'package:ampdent_mobile/core/session.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_controller.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_settings.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_store.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_strings.dart';
import 'package:ampdent_mobile/features/app_lock/phone_auth.dart';
import 'package:ampdent_mobile/features/app_lock/pin_code.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_lock_test_support.dart';

void main() {
  late LockTestEnv env;

  tearDown(() => env.close());

  /// What the next launch of the app would find.
  Future<AppLockSettings> nextLaunch({bool databaseExisted = true}) =>
      bootstrapAppLock(
        db: env.app.db,
        vault: env.vault,
        databaseExisted: databaseExisted,
      );

  group('turning the lock on', () {
    setUp(() async => env = await LockTestEnv.open());

    test('a new install has no lock', () async {
      expect(env.state.enabled, isFalse);
      expect(env.state.locked, isFalse);
      expect(await nextLaunch(), AppLockSettings.off);
      expect(env.vault.values, isEmpty);
    });

    test('keeps the app open now and locks it at the next launch', () async {
      await env.lock.turnOn(testPin);
      expect(env.state.enabled, isTrue);
      expect(env.state.locked, isFalse);
      final found = await nextLaunch();
      expect(found.enabled, isTrue);
      expect(found.biometric, isFalse);
      expect(found.timeout, AppLockTimeout.fiveMinutes);
      expect(await env.audited(), [AppLockStrings.auditTurnedOn]);
    });

    test('the PIN itself is stored nowhere', () async {
      await env.lock.turnOn(testPin);
      expect(env.vault.values.keys, [appLockPinVaultKey]);
      expect(env.vault.values[appLockPinVaultKey], isNot(contains(testPin)));
      final rows = await env.app.db
          .customSelect('SELECT * FROM sync_state')
          .get();
      for (final row in rows) {
        expect('${row.data}', isNot(contains(testPin)));
      }
      final audit = await env.app.db
          .customSelect('SELECT * FROM audit_events')
          .get();
      for (final row in audit) {
        expect('${row.data}', isNot(contains(testPin)));
      }
    });

    test('a phone with no screen lock of its own cannot turn it on', () async {
      env.phone.screenLockSet = false;
      expect(await env.lock.turnOn(testPin), isFalse);
      expect(env.state.enabled, isFalse);
      expect(env.vault.values, isEmpty);
      expect((await nextLaunch()).enabled, isFalse);
      expect(await env.audited(), isEmpty);

      env.phone.screenLockSet = true;
      expect(await env.lock.turnOn(testPin), isTrue);
      expect(env.state.enabled, isTrue);
    });

    test('a lock that is on is not turned on again with another PIN', () async {
      await env.lock.turnOn(testPin);
      await expectLater(env.lock.turnOn(otherPin), throwsStateError);
      expect(await env.lock.checkPin(testPin), PinCheck.right);
      expect(await env.lock.checkPin(otherPin), PinCheck.wrong);
    });

    test('a vault that cannot store the PIN leaves the lock off', () async {
      env.vault.failWrites = true;
      await expectLater(
        env.lock.turnOn(testPin),
        throwsA(isA<DeviceVaultException>()),
      );
      expect(env.state.enabled, isFalse);
      expect((await nextLaunch()).enabled, isFalse);
    });
  });

  group('the PIN', () {
    setUp(() async => env = await LockTestEnv.open(pin: testPin));

    test('an app that starts with the lock on starts locked', () {
      expect(env.state.locked, isTrue);
    });

    test('the right PIN unlocks, a wrong one does not', () async {
      expect(await env.lock.unlockWithPin(otherPin), PinCheck.wrong);
      expect(env.state.locked, isTrue);
      expect(await env.lock.unlockWithPin(testPin), PinCheck.right);
      expect(env.state.locked, isFalse);
      expect(env.state.settings.failedAttempts, 0);
    });

    test('the fifth wrong PIN starts a wait that the right PIN cannot '
        'skip', () async {
      for (var i = 0; i < 4; i++) {
        expect(await env.lock.unlockWithPin(otherPin), PinCheck.wrong);
        expect(
          env.lock.waitLeft(),
          Duration.zero,
          reason: 'try ${i + 1} is free',
        );
      }
      expect(await env.lock.unlockWithPin(otherPin), PinCheck.wrong);
      expect(env.lock.waitLeft(), const Duration(seconds: 30));
      expect(await env.lock.unlockWithPin(testPin), PinCheck.mustWait);
      expect(env.state.locked, isTrue);
      // A try during the wait is not counted either.
      expect(env.state.settings.failedAttempts, 5);

      env.advance(const Duration(seconds: 30));
      expect(await env.lock.unlockWithPin(otherPin), PinCheck.wrong);
      expect(env.lock.waitLeft(), const Duration(minutes: 1));
      env.advance(const Duration(minutes: 1));
      expect(await env.lock.unlockWithPin(testPin), PinCheck.right);
      expect(env.state.locked, isFalse);
      expect(await env.stored(), const AppLockSettings(enabled: true));
    });

    test(
      'closing the app does not clear the wrong tries or the wait',
      () async {
        for (var i = 0; i < 6; i++) {
          await env.lock.unlockWithPin(otherPin);
          env.advance(const Duration(minutes: 1));
        }
        final found = await nextLaunch();
        expect(found.failedAttempts, 6);
        expect(found.waitLeft(env.moment), Duration.zero);
        expect(found.waitLeft(found.lastFailure!), const Duration(minutes: 1));
      },
    );

    test('no number of wrong PINs deletes anything', () async {
      final patients = env.app.repos.patients;
      await env.app.addPatient(testPatient());
      for (var i = 0; i < 40; i++) {
        await env.lock.unlockWithPin(otherPin);
        env.advance(const Duration(hours: 2));
      }
      expect(env.state.settings.failedAttempts, 40);
      expect(await patients.getById(testPatientId), isNotNull);
      expect(await env.lock.unlockWithPin(testPin), PinCheck.right);
    });

    test("moving the phone's clock does not shorten or stretch a "
        'wait', () async {
      for (var i = 0; i < 5; i++) {
        await env.lock.unlockWithPin(otherPin);
      }
      for (final by in const [Duration(days: 1), Duration(days: -400)]) {
        env.setPhoneClock(by);
        expect(await env.lock.unlockWithPin(testPin), PinCheck.mustWait);
        expect(env.lock.waitLeft(), const Duration(seconds: 30));
      }
      env.advance(const Duration(seconds: 29));
      expect(await env.lock.unlockWithPin(testPin), PinCheck.mustWait);
      env.advance(const Duration(seconds: 1));
      expect(await env.lock.unlockWithPin(testPin), PinCheck.right);
    });

    test('a phone restarted during a wait starts it again, once', () async {
      await env.close();
      // Two minutes after a restart; the wrong PINs came three days in, and
      // the clock was moved a month on as well.
      env = await LockTestEnv.open(
        pin: testPin,
        wrongPins: 8,
        lastFailure: LockMoment(
          lockTestStart.subtract(const Duration(days: 30)),
          uptime: const Duration(days: 3),
        ),
        uptime: const Duration(minutes: 2),
      );
      expect(env.lock.waitLeft(), const Duration(minutes: 15));
      expect(await env.lock.unlockWithPin(testPin), PinCheck.mustWait);
      final stored = await env.stored();
      expect(stored.failedAttempts, 8);
      expect(stored.lastFailure!.uptime, const Duration(minutes: 2));
      expect(
        stored.waitLeft(
          LockMoment(lockTestStart, uptime: const Duration(minutes: 17)),
        ),
        Duration.zero,
      );
    });

    test('without an uptime a clock set back restarts the wait from '
        'now', () async {
      await env.close();
      env = await LockTestEnv.open(pin: testPin, uptime: null);
      for (var i = 0; i < 5; i++) {
        await env.lock.unlockWithPin(otherPin);
      }
      env.setPhoneClock(const Duration(days: -2));
      expect(await env.lock.unlockWithPin(testPin), PinCheck.mustWait);
      expect(env.lock.waitLeft(), const Duration(seconds: 30));
      env.advance(const Duration(seconds: 30));
      expect(await env.lock.unlockWithPin(testPin), PinCheck.right);
    });

    test('a vault that cannot be read neither unlocks nor counts a '
        'try', () async {
      env.vault.unavailable = true;
      expect(await env.lock.unlockWithPin(testPin), PinCheck.unavailable);
      expect(env.state.locked, isTrue);
      expect(env.state.settings.failedAttempts, 0);
      env.vault.unavailable = false;
      expect(await env.lock.unlockWithPin(testPin), PinCheck.right);
    });

    test('a phone that lost the PIN stays locked and says so', () async {
      env.vault.values.clear();
      expect(await env.lock.unlockWithPin(testPin), PinCheck.pinLost);
      expect(env.state.locked, isTrue);
      env.vault.values[appLockPinVaultKey] = 'damaged';
      expect(await env.lock.unlockWithPin(testPin), PinCheck.pinLost);
    });

    test('changing the PIN needs the current one', () async {
      await env.lock.unlockWithPin(testPin);
      expect(
        await env.lock.changePin(current: otherPin, next: '9731'),
        PinCheck.wrong,
      );
      expect(await env.lock.checkPin(testPin), PinCheck.right);
      expect(
        await env.lock.changePin(current: testPin, next: '9731'),
        PinCheck.right,
      );
      expect(await env.lock.checkPin(testPin), PinCheck.wrong);
      expect(await env.lock.checkPin('9731'), PinCheck.right);
      expect(await env.audited(), [AppLockStrings.auditPinChanged]);
    });

    test('turning the lock off needs the PIN and removes it', () async {
      await env.lock.unlockWithPin(testPin);
      expect(await env.lock.turnOff(otherPin), PinCheck.wrong);
      expect(env.state.enabled, isTrue);
      expect(await env.lock.turnOff(testPin), PinCheck.right);
      expect(env.state.enabled, isFalse);
      expect(env.vault.values, isEmpty);
      expect((await nextLaunch()).enabled, isFalse);
      expect(await env.audited(), [AppLockStrings.auditTurnedOff]);
    });

    test('the timeout chosen survives turning the lock off and on', () async {
      await env.lock.unlockWithPin(testPin);
      await env.lock.setTimeout(AppLockTimeout.fifteenMinutes);
      await env.lock.turnOff(testPin);
      await env.lock.turnOn(otherPin);
      expect((await nextLaunch()).timeout, AppLockTimeout.fifteenMinutes);
    });
  });

  group('being away', () {
    setUp(() async {
      env = await LockTestEnv.open(pin: testPin);
      await env.lock.unlockWithPin(testPin);
    });

    test('locks after the chosen time out of sight, not before', () async {
      env.lock.appHidden();
      env.advance(const Duration(minutes: 4, seconds: 59));
      env.lock.appShown();
      expect(env.state.locked, isFalse);

      env.lock.appHidden();
      env.advance(const Duration(minutes: 5));
      env.lock.appShown();
      expect(env.state.locked, isTrue);
    });

    test('the time away is counted from when the app first left', () async {
      env.lock.appHidden();
      env.advance(const Duration(minutes: 3));
      // `hidden` then `paused`, and `hidden` again on the way back.
      env.lock.appHidden();
      env.advance(const Duration(minutes: 3));
      env.lock.appHidden();
      env.lock.appShown();
      expect(env.state.locked, isTrue);
    });

    test('coming back twice does not lock a second time', () async {
      env.lock.appHidden();
      env.advance(const Duration(minutes: 1));
      env.lock.appShown();
      env.advance(const Duration(hours: 1));
      // The app was in front for that hour.
      env.lock.appShown();
      expect(env.state.locked, isFalse);
    });

    test('follows the chosen timeout', () async {
      await env.lock.setTimeout(AppLockTimeout.oneMinute);
      env.lock.appHidden();
      env.advance(const Duration(minutes: 1));
      env.lock.appShown();
      expect(env.state.locked, isTrue);
    });

    test("moving the phone's clock while away changes nothing", () async {
      env.lock.appHidden();
      env.advance(const Duration(minutes: 6));
      env.setPhoneClock(const Duration(minutes: -5));
      env.lock.appShown();
      expect(env.state.locked, isTrue);

      await env.lock.unlockWithPin(testPin);
      env.lock.appHidden();
      env.setPhoneClock(const Duration(hours: 5));
      env.lock.appShown();
      expect(env.state.locked, isFalse);
    });

    test('without an uptime a clock set back while away locks', () async {
      await env.close();
      env = await LockTestEnv.open(pin: testPin, uptime: null);
      await env.lock.unlockWithPin(testPin);
      env.lock.appHidden();
      env.setPhoneClock(const Duration(minutes: -10));
      env.lock.appShown();
      expect(env.state.locked, isTrue);
    });

    test('Lock now locks at once', () {
      env.lock.lockNow();
      expect(env.state.locked, isTrue);
    });

    test('with the lock off nothing ever locks', () async {
      await env.lock.turnOff(testPin);
      env.lock.lockNow();
      env.lock.appHidden();
      env.advance(const Duration(days: 3));
      env.lock.appShown();
      expect(env.state.locked, isFalse);
    });
  });

  group('fingerprint or face', () {
    setUp(() async {
      env = await LockTestEnv.open(pin: testPin);
      await env.lock.unlockWithPin(testPin);
    });

    test('is turned on only after the phone has recognised the '
        'person', () async {
      env.phone.biometricAnswer = PhoneAuthResult.notPassed;
      expect(await env.lock.setBiometric(on: true), PhoneAuthResult.notPassed);
      expect(env.state.settings.biometric, isFalse);

      env.phone.biometricAnswer = PhoneAuthResult.passed;
      expect(await env.lock.setBiometric(on: true), PhoneAuthResult.passed);
      expect((await nextLaunch()).biometric, isTrue);
      expect(await env.audited(), [AppLockStrings.auditBiometricOn]);
    });

    test('cannot be turned on for a phone with none enrolled', () async {
      env.phone.enrolled = false;
      expect(await env.lock.setBiometric(on: true), PhoneAuthResult.notSetUp);
      expect(env.phone.biometricAsked, isEmpty);
      expect(env.state.settings.biometric, isFalse);
    });

    test('unlocks when on, also during a wait after wrong PINs', () async {
      await env.lock.setBiometric(on: true);
      env.lock.lockNow();
      for (var i = 0; i < 5; i++) {
        await env.lock.unlockWithPin(otherPin);
      }
      expect(env.lock.waitLeft(), greaterThan(Duration.zero));
      expect(await env.lock.unlockWithBiometric(), PhoneAuthResult.passed);
      expect(env.state.locked, isFalse);
    });

    test('does not unlock when the phone says no', () async {
      await env.lock.setBiometric(on: true);
      env.lock.lockNow();
      for (final answer in [
        PhoneAuthResult.notPassed,
        PhoneAuthResult.notSetUp,
        PhoneAuthResult.unavailable,
      ]) {
        env.phone.biometricAnswer = answer;
        expect(await env.lock.unlockWithBiometric(), answer);
        expect(env.state.locked, isTrue);
      }
    });

    test('is never asked for while it is off', () async {
      env.lock.lockNow();
      expect(await env.lock.unlockWithBiometric(), PhoneAuthResult.notSetUp);
      expect(env.phone.biometricAsked, isEmpty);
      expect(env.state.locked, isTrue);
    });

    test('turning the lock off turns it off too', () async {
      await env.lock.setBiometric(on: true);
      await env.lock.turnOff(testPin);
      await env.lock.turnOn(testPin);
      expect(env.state.settings.biometric, isFalse);
    });
  });

  group('a forgotten PIN', () {
    setUp(() async => env = await LockTestEnv.open(pin: testPin));

    test("is reset with the phone's screen lock, and nothing else "
        'changes', () async {
      await env.app.addPatient(testPatient());
      for (var i = 0; i < 7; i++) {
        await env.lock.unlockWithPin(otherPin);
        env.advance(const Duration(hours: 1));
      }
      expect(await env.lock.confirmScreenLock(), PhoneAuthResult.passed);
      expect(env.phone.screenLockAsked, [AppLockStrings.resetReason]);
      expect(env.state.resetAllowed, isTrue);
      expect(env.state.locked, isTrue, reason: 'locked until a PIN is chosen');

      await env.lock.resetPin('9731');
      expect(env.state.locked, isFalse);
      expect(env.state.resetAllowed, isFalse);
      expect(await env.stored(), const AppLockSettings(enabled: true));
      expect(await env.lock.checkPin('9731'), PinCheck.right);
      env.lock.lockNow();
      expect(await env.lock.unlockWithPin(testPin), PinCheck.wrong);
      expect(await env.app.repos.patients.getById(testPatientId), isNotNull);
      expect(await env.audited(), [AppLockStrings.auditPinReset]);
    });

    test('is not reset when the phone does not confirm', () async {
      for (final answer in [
        PhoneAuthResult.notPassed,
        PhoneAuthResult.notSetUp,
        PhoneAuthResult.unavailable,
      ]) {
        env.phone.screenLockAnswer = answer;
        expect(await env.lock.confirmScreenLock(), answer);
        expect(env.state.resetAllowed, isFalse);
        await expectLater(env.lock.resetPin('9731'), throwsStateError);
      }
      expect(await env.lock.unlockWithPin(testPin), PinCheck.right);
    });

    test('a reset left half-way starts again with the phone', () async {
      await env.lock.confirmScreenLock();
      env.lock.appHidden();
      env.lock.appShown();
      expect(env.state.resetAllowed, isFalse);
      await expectLater(env.lock.resetPin('9731'), throwsStateError);
      expect(env.state.locked, isTrue);
    });

    test('gets a phone that lost the PIN back in', () async {
      env.vault.values.clear();
      expect(await env.lock.unlockWithPin(testPin), PinCheck.pinLost);
      await env.lock.confirmScreenLock();
      await env.lock.resetPin('9731');
      expect(env.state.locked, isFalse);
      expect(PinSecret.decode(env.vault.values[appLockPinVaultKey]), isNotNull);
    });
  });

  group('across installs and wipes', () {
    test('a new database removes a PIN left in the vault by an earlier '
        'install', () async {
      env = await LockTestEnv.open();
      env.vault.values[appLockPinVaultKey] = PinSecret.of(
        testPin,
        rounds: 2,
      ).encode();
      expect((await nextLaunch(databaseExisted: false)).enabled, isFalse);
      expect(env.vault.values, isEmpty);
    });

    test('a vault that cannot be reached does not stop the launch', () async {
      env = await LockTestEnv.open(pin: testPin);
      env.vault.unavailable = true;
      expect((await nextLaunch(databaseExisted: false)).enabled, isTrue);
      expect((await nextLaunch()).enabled, isTrue);
    });

    test('wiping the local store keeps the lock: it is the phone\'s', () async {
      env = await LockTestEnv.open(pin: testPin);
      await env.lock.unlockWithPin(testPin);
      await wipeLocalStore(
        env.app.db,
        storeDirectory: () async => throw const FileSystemException('none'),
      );
      env.container.read(appSessionProvider.notifier).reset();
      expect((await nextLaunch()).enabled, isTrue);
      // No clinic to audit for; the lock still works.
      env.lock.lockNow();
      expect(await env.lock.unlockWithPin(testPin), PinCheck.right);
      expect(
        await env.lock.changePin(current: testPin, next: '9731'),
        PinCheck.right,
      );
    });

    test(
      'the lock is device-local: nothing of it is queued for sync',
      () async {
        env = await LockTestEnv.open();
        final before = await env.app.db
            .customSelect('SELECT COUNT(*) AS n FROM sync_outbox')
            .getSingle();
        await env.lock.turnOn(testPin);
        await env.lock.setTimeout(AppLockTimeout.oneMinute);
        final after = await env.app.db
            .customSelect('SELECT COUNT(*) AS n FROM sync_outbox')
            .getSingle();
        expect(after.read<int>('n'), before.read<int>('n'));
        expect(
          await DriftSyncStateRepository(env.app.db).read(AppStateKeys.appLock),
          isNotNull,
        );
      },
    );
  });
}
