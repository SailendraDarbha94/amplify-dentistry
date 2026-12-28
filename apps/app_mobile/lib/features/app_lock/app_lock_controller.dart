/// The app lock's state and every change to it: locking when the app has
/// been out of sight, checking a PIN with a growing wait after wrong ones,
/// fingerprint or face, and the reset of a forgotten PIN.
///
/// The lock is a cover and nothing more (`app_lock_gate.dart`). Locking
/// stops, saves and discards nothing: pages, forms and a dictation carry on
/// underneath and are there again after the PIN. No number of wrong PINs
/// deletes anything, because the phone may hold records that have not
/// synced; a forgotten PIN is reset with the phone's own screen lock.
library;

import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_lock_settings.dart';
import 'app_lock_store.dart';
import 'app_lock_strings.dart';
import 'phone_auth.dart';
import 'phone_uptime.dart';
import 'pin_code.dart';

/// How a PIN check ended.
enum PinCheck {
  /// It is the PIN.
  right,

  /// It is not; the try was counted.
  wrong,

  /// Not checked: a wait after wrong PINs is running.
  mustWait,

  /// Not checked: this phone's vault no longer holds the PIN's check value,
  /// so only a reset gets in.
  pinLost,

  /// Not checked: the vault could not be read right now.
  unavailable,
}

/// The app lock as the app sees it.
@immutable
class AppLockState {
  /// Creates a state.
  const AppLockState({
    required this.settings,
    required this.locked,
    this.resetAllowed = false,
  });

  /// What this phone has stored about the lock.
  final AppLockSettings settings;

  /// Whether the lock screen covers the app.
  final bool locked;

  /// Whether the phone's screen lock has just been confirmed, so a new PIN
  /// may be chosen without the old one.
  final bool resetAllowed;

  /// Whether the lock is turned on.
  bool get enabled => settings.enabled;

  /// Returns a copy with the given fields replaced.
  AppLockState copyWith({
    AppLockSettings? settings,
    bool? locked,
    bool? resetAllowed,
  }) => AppLockState(
    settings: settings ?? this.settings,
    locked: locked ?? this.locked,
    resetAllowed: resetAllowed ?? this.resetAllowed,
  );
}

/// The lock as `main` found it (`bootstrapAppLock`); off unless overridden.
final Provider<AppLockSettings> initialAppLockProvider =
    Provider<AppLockSettings>((ref) => AppLockSettings.off);

/// The device vault; tests override it with a fake.
final Provider<DeviceVault> deviceVaultProvider = Provider<DeviceVault>(
  (ref) => const PlatformDeviceVault(),
);

/// The phone's own checks; tests override them with a fake.
final Provider<PhoneAuth> phoneAuthProvider = Provider<PhoneAuth>(
  (ref) => LocalPhoneAuth(),
);

/// Time since the phone was started, sleep included; tests move it.
final Provider<Duration? Function()> phoneUptimeProvider =
    Provider<Duration? Function()>((ref) => phoneUptime);

/// PBKDF2 rounds for a new PIN; tests lower them.
final Provider<int> pinHashRoundsProvider = Provider<int>(
  (ref) => pinHashRounds,
);

/// Where the lock is kept.
final Provider<AppLockStore> appLockStoreProvider = Provider<AppLockStore>(
  (ref) => AppLockStore(
    state: DriftSyncStateRepository(ref.watch(databaseProvider)),
    vault: ref.watch(deviceVaultProvider),
  ),
);

/// The app lock.
final NotifierProvider<AppLockController, AppLockState> appLockProvider =
    NotifierProvider<AppLockController, AppLockState>(AppLockController.new);

/// Holds the [AppLockState]; see the library comment.
class AppLockController extends Notifier<AppLockState> {
  static const Logger _log = Logger('app-lock');

  /// When the app went out of sight, while it is.
  LockMoment? _awaySince;

  @override
  AppLockState build() {
    var initial = ref.watch(initialAppLockProvider);
    final now = _now();
    if (initial.waitStartLost(now)) {
      // The phone was restarted during a wait: it runs again from here.
      initial = initial.copyWith(lastFailure: now);
      unawaited(_store.writeSettings(initial));
    }
    // An app that starts with the lock on starts locked.
    return AppLockState(settings: initial, locked: initial.enabled);
  }

  AppLockStore get _store => ref.read(appLockStoreProvider);

  LockMoment _now() => LockMoment(
    ref.read(clockProvider)(),
    uptime: ref.read(phoneUptimeProvider)(),
  );

  Future<void> _save(AppLockSettings settings) async {
    state = state.copyWith(settings: settings);
    await _store.writeSettings(settings);
  }

  PinSecret _secretOf(String pin) {
    assert(pinProblem(pin) == null, 'the page checks the PIN first');
    return PinSecret.of(pin, rounds: ref.read(pinHashRoundsProvider));
  }

  /// How long the next PIN must still wait; zero when one may be tried now.
  Duration waitLeft() => state.settings.waitLeft(_now());

  /// The app went out of sight (another app, the home screen, the phone's
  /// screen off). Only the time is noted; whether to lock is decided when it
  /// comes back, since nothing runs reliably in between.
  ///
  /// Coming back passes through "out of sight" once more before "in sight"
  /// (Flutter reports paused, hidden, inactive, resumed). That is not a
  /// second leaving: on a phone whose screen-lock check is a page of its own,
  /// the answer can arrive first, and dropping it here would ask again for
  /// ever.
  void appHidden() {
    if (_awaySince != null) return;
    _awaySince = _now();
    // A reset that was left half-way starts again with the phone's check.
    if (state.resetAllowed) state = state.copyWith(resetAllowed: false);
  }

  /// The app is in sight again: locks when it was away for the chosen time.
  void appShown() {
    final since = _awaySince;
    _awaySince = null;
    if (since == null || !state.enabled || state.locked) return;
    if (lockDue(
      awaySince: since,
      now: _now(),
      timeout: state.settings.timeout,
    )) {
      _lock();
    }
  }

  /// Locks at once (Settings > App lock > Lock now).
  void lockNow() {
    if (state.enabled) _lock();
  }

  void _lock() => state = state.copyWith(locked: true, resetAllowed: false);

  void _unlock() {
    _awaySince = null;
    state = state.copyWith(locked: false, resetAllowed: false);
  }

  /// Checks [pin] and counts a wrong one. Does not unlock.
  Future<PinCheck> checkPin(String pin) async {
    await restartLostWait();
    if (waitLeft() > Duration.zero) return PinCheck.mustWait;
    final PinSecret? secret;
    try {
      secret = await _store.readPin();
    } on DeviceVaultException catch (e) {
      _log.warning('could not read the PIN check value: $e');
      return PinCheck.unavailable;
    }
    if (secret == null) return PinCheck.pinLost;
    final settings = state.settings;
    if (!secret.matches(pin)) {
      await _save(
        settings.copyWith(
          failedAttempts: settings.failedAttempts + 1,
          lastFailure: _now(),
        ),
      );
      return PinCheck.wrong;
    }
    if (settings.failedAttempts != 0) {
      await _save(settings.copyWith(failedAttempts: 0, clearLastFailure: true));
    }
    return PinCheck.right;
  }

  /// Starts the wait again from now when the time since the last wrong PIN
  /// can no longer be told, which would otherwise stretch it without end (on
  /// a phone whose uptime cannot be read, a clock set back does this).
  Future<void> restartLostWait() async {
    final now = _now();
    if (!state.settings.waitStartLost(now)) return;
    await _save(state.settings.copyWith(lastFailure: now));
  }

  /// Unlocks with [pin].
  Future<PinCheck> unlockWithPin(String pin) async {
    final result = await checkPin(pin);
    if (result == PinCheck.right && ref.mounted) _unlock();
    return result;
  }

  /// Unlocks with a fingerprint or face, when that is turned on. A wait
  /// after wrong PINs does not stop it: the phone keeps its own count.
  Future<PhoneAuthResult> unlockWithBiometric() async {
    if (!state.locked || !state.settings.biometric) {
      return PhoneAuthResult.notSetUp;
    }
    final result = await ref
        .read(phoneAuthProvider)
        .biometric(AppLockStrings.unlockReason);
    if (result == PhoneAuthResult.passed && ref.mounted) _unlock();
    return result;
  }

  /// Whether the phone has a screen lock of its own, which the app lock
  /// needs before it turns on: it is the only way back in after a forgotten
  /// PIN, and without one anybody could set one and reset the PIN.
  Future<bool> phoneHasScreenLock() =>
      ref.read(phoneAuthProvider).hasScreenLock();

  /// Turns the lock on with [pin]; the app stays open. Answers false, with
  /// nothing changed, on a phone that has no screen lock of its own. Throws
  /// [DeviceVaultException] when the PIN could not be stored, and then
  /// nothing has changed either.
  ///
  /// Only for a lock that is off: a lock that is on gets a new PIN from
  /// [changePin] or [resetPin], which ask for the old one or the phone's
  /// screen lock first.
  Future<bool> turnOn(String pin) async {
    if (state.enabled) throw StateError('The app lock is already on.');
    if (!await phoneHasScreenLock() || !ref.mounted) return false;
    await _store.writePin(_secretOf(pin));
    await _save(
      AppLockSettings(enabled: true, timeout: state.settings.timeout),
    );
    await _audit(AppLockStrings.auditTurnedOn, enabled: (false, true));
    return true;
  }

  /// Turns the lock off when [pin] is the PIN.
  Future<PinCheck> turnOff(String pin) async {
    final result = await checkPin(pin);
    if (result != PinCheck.right) return result;
    // Off in the database first: a launch that stops here has no lock and a
    // check value that opens nothing.
    await _save(AppLockSettings(timeout: state.settings.timeout));
    await _store.forgetPin();
    await _audit(AppLockStrings.auditTurnedOff, enabled: (true, false));
    return result;
  }

  /// Replaces the PIN with [next] when [current] is the PIN. Throws
  /// [DeviceVaultException] when [next] could not be stored; the old PIN
  /// stays.
  Future<PinCheck> changePin({
    required String current,
    required String next,
  }) async {
    final result = await checkPin(current);
    if (result != PinCheck.right) return result;
    await _store.writePin(_secretOf(next));
    await _audit(AppLockStrings.auditPinChanged);
    return result;
  }

  /// Sets how long the app may be out of sight before it locks.
  Future<void> setTimeout(AppLockTimeout timeout) =>
      _save(state.settings.copyWith(timeout: timeout));

  /// Turns fingerprint or face unlock on or off. Turning it on asks the
  /// phone for one first, so it is never on for a phone that cannot check.
  Future<PhoneAuthResult> setBiometric({required bool on}) async {
    if (!state.enabled) return PhoneAuthResult.notSetUp;
    if (on) {
      final phone = ref.read(phoneAuthProvider);
      if (!await phone.hasBiometrics()) return PhoneAuthResult.notSetUp;
      final result = await phone.biometric(
        AppLockStrings.enableBiometricReason,
      );
      if (result != PhoneAuthResult.passed || !ref.mounted) return result;
    }
    await _save(state.settings.copyWith(biometric: on));
    await _audit(
      on ? AppLockStrings.auditBiometricOn : AppLockStrings.auditBiometricOff,
    );
    return PhoneAuthResult.passed;
  }

  /// Asks for the phone's own screen lock. When it passes, a new PIN may be
  /// chosen with [resetPin] until the app next goes out of sight.
  Future<PhoneAuthResult> confirmScreenLock() async {
    final result = await ref
        .read(phoneAuthProvider)
        .screenLock(AppLockStrings.resetReason);
    if (result == PhoneAuthResult.passed && ref.mounted) {
      state = state.copyWith(resetAllowed: true);
    }
    return result;
  }

  /// Sets [pin] as the new PIN after [confirmScreenLock], clears the wrong
  /// tries and unlocks. Nothing else on the phone changes. Throws
  /// [DeviceVaultException] when the PIN could not be stored.
  Future<void> resetPin(String pin) async {
    if (!state.resetAllowed) {
      throw StateError("The phone's screen lock was not confirmed");
    }
    await _store.writePin(_secretOf(pin));
    await _save(
      state.settings.copyWith(
        enabled: true,
        failedAttempts: 0,
        clearLastFailure: true,
      ),
    );
    await _audit(AppLockStrings.auditPinReset);
    if (ref.mounted) _unlock();
  }

  /// Notes a change of the lock in the audit log, which stays on the phone.
  /// Never the PIN. A phone without a clinic (the store was wiped) has no
  /// one to record it for; a failure here never undoes the change.
  Future<void> _audit(String what, {(bool, bool)? enabled}) async {
    final session = ref.read(appSessionProvider);
    if (!session.hasClinic || session.memberId == null) return;
    try {
      await ref
          .read(auditRepositoryProvider)
          .append(
            session.actor,
            action: AuditAction.settingsChange,
            entityType: 'AppLock',
            entityId: session.deviceId,
            before: enabled == null ? null : {'enabled': enabled.$1},
            after: enabled == null ? null : {'enabled': enabled.$2},
            reason: what,
          );
    } on Object catch (e) {
      _log.warning('app lock change not audited (${e.runtimeType})');
    }
  }
}
