/// The app lock's settings and its two rules: when being away locks the app,
/// and how long a wrong PIN makes the next try wait. Pure Dart, no I/O.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// How long the app may be out of sight before it asks for the PIN again.
/// Never "at once": sending a WhatsApp message, taking a photo and printing
/// all leave the app for a moment.
enum AppLockTimeout {
  /// One minute.
  oneMinute(Duration(minutes: 1)),

  /// Five minutes, the default.
  fiveMinutes(Duration(minutes: 5)),

  /// Fifteen minutes.
  fifteenMinutes(Duration(minutes: 15));

  const AppLockTimeout(this.away);

  /// Time out of sight that locks the app.
  final Duration away;
}

/// Wrong PINs in a row that cost nothing; the next one starts the waits.
const int freeWrongPins = 4;

/// The wait after each wrong PIN past [freeWrongPins]; the last one repeats.
/// Nothing is ever deleted for a wrong PIN: the phone may hold records that
/// have not synced.
const List<Duration> wrongPinWaits = [
  Duration(seconds: 30),
  Duration(minutes: 1),
  Duration(minutes: 5),
  Duration(minutes: 15),
  Duration(hours: 1),
];

/// The wait [failedAttempts] wrong PINs in a row have earned.
Duration waitAfterWrongPins(int failedAttempts) {
  final past = failedAttempts - freeWrongPins;
  if (past <= 0) return Duration.zero;
  return wrongPinWaits[past > wrongPinWaits.length
      ? wrongPinWaits.length - 1
      : past - 1];
}

/// A moment as the lock remembers it. The phone's date and time can be moved
/// by whoever holds the phone, so the time since it was started
/// (`phone_uptime.dart`) counts whenever both moments have it.
@immutable
class LockMoment {
  /// Creates a moment.
  const LockMoment(this.clock, {this.uptime});

  /// The phone's date and time.
  final DateTime clock;

  /// Time since the phone was started; null where it could not be read.
  final Duration? uptime;

  /// The time that passed from [earlier] to this moment, or null when it
  /// cannot be told: the phone was restarted in between, or, without an
  /// uptime to go by, its clock was set back. After a restart the uptime can
  /// already have passed the earlier one again; the answer is then too
  /// short, never too long.
  Duration? since(LockMoment earlier) {
    final (now, then) = (uptime, earlier.uptime);
    final passed = now != null && then != null
        ? now - then
        : clock.difference(earlier.clock);
    return passed.isNegative ? null : passed;
  }

  @override
  bool operator ==(Object other) =>
      other is LockMoment && other.clock == clock && other.uptime == uptime;

  @override
  int get hashCode => Object.hash(clock, uptime);
}

/// Whether the app, out of sight since [awaySince], must ask for the PIN at
/// [now]. Time that cannot be told locks too.
bool lockDue({
  required LockMoment awaySince,
  required LockMoment now,
  required AppLockTimeout timeout,
}) {
  final away = now.since(awaySince);
  return away == null || away >= timeout.away;
}

/// What this phone remembers about its app lock, in the device-local
/// `sync_state` table (`AppStateKeys.appLock`). It never syncs: a lock set
/// on one phone says nothing about another.
@immutable
class AppLockSettings {
  /// Creates the settings.
  const AppLockSettings({
    this.enabled = false,
    this.biometric = false,
    this.timeout = AppLockTimeout.fiveMinutes,
    this.failedAttempts = 0,
    this.lastFailure,
  });

  /// No lock: how every install starts.
  static const AppLockSettings off = AppLockSettings();

  /// Whether the app asks for the PIN.
  final bool enabled;

  /// Whether a fingerprint or face may stand in for the PIN.
  final bool biometric;

  /// Time out of sight that locks the app.
  final AppLockTimeout timeout;

  /// Wrong PINs in a row since the last right one.
  final int failedAttempts;

  /// When the last wrong PIN was entered.
  final LockMoment? lastFailure;

  /// How long the next PIN must still wait at [now]; zero when it may be
  /// tried. While the time since the last wrong PIN cannot be told
  /// ([waitStartLost]) that is the whole wait.
  Duration waitLeft(LockMoment now) {
    final wait = waitAfterWrongPins(failedAttempts);
    final last = lastFailure;
    if (wait == Duration.zero || last == null) return Duration.zero;
    final left = wait - (now.since(last) ?? Duration.zero);
    return left.isNegative ? Duration.zero : left;
  }

  /// Whether the time since the last wrong PIN cannot be told at [now]. The
  /// wait must then start again from [now], or it would never run down.
  bool waitStartLost(LockMoment now) {
    final last = lastFailure;
    return last != null && now.since(last) == null;
  }

  /// Returns a copy with the given fields replaced; [clearLastFailure]
  /// removes the time of the last wrong PIN.
  AppLockSettings copyWith({
    bool? enabled,
    bool? biometric,
    AppLockTimeout? timeout,
    int? failedAttempts,
    LockMoment? lastFailure,
    bool clearLastFailure = false,
  }) => AppLockSettings(
    enabled: enabled ?? this.enabled,
    biometric: biometric ?? this.biometric,
    timeout: timeout ?? this.timeout,
    failedAttempts: failedAttempts ?? this.failedAttempts,
    lastFailure: clearLastFailure ? null : lastFailure ?? this.lastFailure,
  );

  /// The stored form.
  String encode() => jsonEncode({
    'enabled': enabled,
    'biometric': biometric,
    'timeout': timeout.name,
    'failedAttempts': failedAttempts,
    'lastFailureAt': lastFailure?.clock.toUtc().toIso8601String(),
    'lastFailureUptimeMs': lastFailure?.uptime?.inMilliseconds,
  });

  /// The settings in [stored]; [off] when there are none. A value that
  /// cannot be read keeps the lock on with nothing else known, so damage
  /// never opens the app.
  static AppLockSettings decode(String? stored) {
    if (stored == null || stored.isEmpty) return off;
    try {
      final json = jsonDecode(stored);
      if (json is! Map) return const AppLockSettings(enabled: true);
      final failed = json['failedAttempts'];
      final failureAt = json['lastFailureAt'];
      final failureClock = failureAt is String
          ? DateTime.tryParse(failureAt)
          : null;
      final failureUptime = json['lastFailureUptimeMs'];
      return AppLockSettings(
        enabled: json['enabled'] != false,
        biometric: json['biometric'] == true,
        timeout: AppLockTimeout.values.firstWhere(
          (t) => t.name == json['timeout'],
          orElse: () => AppLockTimeout.fiveMinutes,
        ),
        failedAttempts: failed is int && failed > 0 ? failed : 0,
        lastFailure: failureClock == null
            ? null
            : LockMoment(
                failureClock,
                uptime: failureUptime is int
                    ? Duration(milliseconds: failureUptime)
                    : null,
              ),
      );
    } on FormatException {
      return const AppLockSettings(enabled: true);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is AppLockSettings &&
      other.enabled == enabled &&
      other.biometric == biometric &&
      other.timeout == timeout &&
      other.failedAttempts == failedAttempts &&
      other.lastFailure == lastFailure;

  @override
  int get hashCode =>
      Object.hash(enabled, biometric, timeout, failedAttempts, lastFailure);
}
