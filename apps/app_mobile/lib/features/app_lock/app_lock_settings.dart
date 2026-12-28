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

/// Whether the app, out of sight since [awaySince], must ask for the PIN at
/// [now]. A clock that went backwards while away locks too.
bool lockDue({
  required DateTime awaySince,
  required DateTime now,
  required AppLockTimeout timeout,
}) => now.isBefore(awaySince) || now.difference(awaySince) >= timeout.away;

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
    this.lastFailureAt,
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
  final DateTime? lastFailureAt;

  /// When the next PIN may be tried, or null when it may be tried at [now].
  /// A clock set back to before the last wrong PIN starts the wait again
  /// from [now].
  DateTime? retryAt(DateTime now) {
    final wait = waitAfterWrongPins(failedAttempts);
    final last = lastFailureAt;
    if (wait == Duration.zero || last == null) return null;
    final from = now.isBefore(last) ? now : last;
    final at = from.add(wait);
    return at.isAfter(now) ? at : null;
  }

  /// Returns a copy with the given fields replaced; [clearLastFailure]
  /// removes the time of the last wrong PIN.
  AppLockSettings copyWith({
    bool? enabled,
    bool? biometric,
    AppLockTimeout? timeout,
    int? failedAttempts,
    DateTime? lastFailureAt,
    bool clearLastFailure = false,
  }) => AppLockSettings(
    enabled: enabled ?? this.enabled,
    biometric: biometric ?? this.biometric,
    timeout: timeout ?? this.timeout,
    failedAttempts: failedAttempts ?? this.failedAttempts,
    lastFailureAt: clearLastFailure
        ? null
        : lastFailureAt ?? this.lastFailureAt,
  );

  /// The stored form.
  String encode() => jsonEncode({
    'enabled': enabled,
    'biometric': biometric,
    'timeout': timeout.name,
    'failedAttempts': failedAttempts,
    'lastFailureAt': lastFailureAt?.toUtc().toIso8601String(),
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
      final lastFailure = json['lastFailureAt'];
      return AppLockSettings(
        enabled: json['enabled'] != false,
        biometric: json['biometric'] == true,
        timeout: AppLockTimeout.values.firstWhere(
          (t) => t.name == json['timeout'],
          orElse: () => AppLockTimeout.fiveMinutes,
        ),
        failedAttempts: failed is int && failed > 0 ? failed : 0,
        lastFailureAt: lastFailure is String
            ? DateTime.tryParse(lastFailure)
            : null,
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
      other.lastFailureAt == lastFailureAt;

  @override
  int get hashCode =>
      Object.hash(enabled, biometric, timeout, failedAttempts, lastFailureAt);
}
