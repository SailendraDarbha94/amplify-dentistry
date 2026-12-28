/// Harness for the app lock tests: the full app (`AppTestEnv`) with an
/// in-memory device vault, a phone whose fingerprint and screen-lock prompts
/// the test answers, and a clock the test moves.
library;

import 'dart:async';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_controller.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_settings.dart';
import 'package:ampdent_mobile/features/app_lock/app_lock_store.dart';
import 'package:ampdent_mobile/features/app_lock/lock_screen.dart';
import 'package:ampdent_mobile/features/app_lock/phone_auth.dart';
import 'package:ampdent_mobile/features/app_lock/pin_code.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/memory_device_vault.dart';
import '../../helpers/test_env.dart';

export '../../helpers/memory_device_vault.dart' show MemoryDeviceVault;
export '../../helpers/test_env.dart';

/// The PIN the fixtures use, and one that is not it.
const String testPin = '2580';
const String otherPin = '1357';

/// When the tests start.
final DateTime lockTestStart = DateTime.utc(2026, 12, 26, 10);

/// How long the phone has been on by then.
const Duration lockTestUptime = Duration(days: 3);

/// A phone whose prompts the test answers.
class FakePhoneAuth implements PhoneAuth {
  /// Whether the phone has a screen lock of its own.
  bool screenLockSet = true;

  /// Whether a fingerprint or face is enrolled.
  bool enrolled = true;

  /// What the fingerprint or face prompt answers.
  PhoneAuthResult biometricAnswer = PhoneAuthResult.passed;

  /// What the screen-lock prompt answers.
  PhoneAuthResult screenLockAnswer = PhoneAuthResult.passed;

  /// The reasons shown, in the order asked.
  final List<String> biometricAsked = [];
  final List<String> screenLockAsked = [];

  @override
  Future<bool> hasScreenLock() async => screenLockSet;

  @override
  Future<bool> hasBiometrics() async => enrolled;

  @override
  Future<PhoneAuthResult> biometric(String reason) async {
    biometricAsked.add(reason);
    return biometricAnswer;
  }

  /// While set, the screen-lock prompt stays open until this completes.
  Completer<PhoneAuthResult>? screenLockPrompt;

  @override
  Future<PhoneAuthResult> screenLock(String reason) async {
    screenLockAsked.add(reason);
    return screenLockPrompt?.future ?? screenLockAnswer;
  }
}

/// The app with the lock's fakes.
class LockTestEnv {
  LockTestEnv._(this.app, this.vault, this.phone, this._clock);

  /// The full app.
  final AppTestEnv app;

  /// The device vault.
  final MemoryDeviceVault vault;

  /// The phone's prompts.
  final FakePhoneAuth phone;

  final _Clock _clock;

  /// Opens the app. With [pin] the lock is already on, as a launch would
  /// find it: the app starts locked.
  static Future<LockTestEnv> open({
    String? pin,
    bool biometric = false,
    AppLockTimeout timeout = AppLockTimeout.fiveMinutes,
    bool withPatient = false,
    List<Override> overrides = const [],
    int wrongPins = 0,
    LockMoment? lastFailure,
    Duration? uptime = lockTestUptime,
  }) async {
    final vault = MemoryDeviceVault();
    final phone = FakePhoneAuth();
    final clock = _Clock()..uptime = uptime;
    final settings = AppLockSettings(
      enabled: pin != null,
      biometric: biometric,
      timeout: timeout,
      failedAttempts: wrongPins,
      lastFailure: lastFailure,
    );
    if (pin != null) {
      vault.values[appLockPinVaultKey] = PinSecret.of(pin, rounds: 2).encode();
    }
    final app = await AppTestEnv.open(
      withPatient: withPatient,
      overrides: [
        deviceVaultProvider.overrideWithValue(vault),
        phoneAuthProvider.overrideWithValue(phone),
        clockProvider.overrideWithValue(() => clock.now),
        phoneUptimeProvider.overrideWithValue(() => clock.uptime),
        // The real count is checked in pin_code_test.dart; two keep the
        // widget tests quick.
        pinHashRoundsProvider.overrideWithValue(2),
        initialAppLockProvider.overrideWithValue(settings),
        ...overrides,
      ],
    );
    if (pin != null) {
      await app.container.read(appLockStoreProvider).writeSettings(settings);
    }
    return LockTestEnv._(app, vault, phone, clock);
  }

  /// The time the app sees.
  DateTime get now => _clock.now;

  /// [now] with the phone's uptime, as the lock stores it.
  LockMoment get moment => LockMoment(_clock.now, uptime: _clock.uptime);

  /// Lets time pass.
  void advance(Duration by) {
    _clock.now = _clock.now.add(by);
    if (_clock.uptime case final up?) _clock.uptime = up + by;
  }

  /// Sets the phone's date and time [by] further, or back, in its settings:
  /// no time passes.
  void setPhoneClock(Duration by) => _clock.now = _clock.now.add(by);

  /// The provider container.
  ProviderContainer get container => app.container;

  /// The lock's controller and state.
  AppLockController get lock => container.read(appLockProvider.notifier);
  AppLockState get state => container.read(appLockProvider);

  /// What the database holds about the lock.
  Future<AppLockSettings> stored() =>
      container.read(appLockStoreProvider).readSettings();

  /// The audit reasons recorded for the lock, oldest first.
  Future<List<String?>> audited() async {
    final events = await DriftAuditRepository(app.db)
        .forEntity(testClinicId, 'AppLock', testDeviceId);
    return [for (final e in events) e.reason];
  }

  /// Releases everything.
  Future<void> close() => app.close();
}

class _Clock {
  DateTime now = lockTestStart;
  Duration? uptime;
}

/// The lock screen.
final Finder lockScreen = find.byKey(lockScreenKey);

/// Taps [pin] on the keypad in front.
Future<void> enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    final key = find.descendant(
      of: find.byType(NumberPad),
      matching: find.text(digit),
    );
    await tester.ensureVisible(key);
    await tester.tap(key);
    await tester.pump();
  }
  await settle(tester);
}

/// The app goes out of sight, as when another app or the home screen comes
/// to the front or the phone's screen turns off.
Future<void> leaveApp(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pump();
}

/// The app comes back to the front.
Future<void> returnToApp(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await settle(tester);
}
