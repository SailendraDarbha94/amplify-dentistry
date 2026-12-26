import 'package:ampdent_mobile/features/app_lock/app_lock_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 26, 10);

  group('waitAfterWrongPins', () {
    test('four wrong PINs cost nothing, then the wait grows to an hour', () {
      expect(
        [
          for (var failed = 0; failed <= 11; failed++)
            waitAfterWrongPins(failed),
        ],
        const [
          Duration.zero,
          Duration.zero,
          Duration.zero,
          Duration.zero,
          Duration.zero,
          Duration(seconds: 30),
          Duration(minutes: 1),
          Duration(minutes: 5),
          Duration(minutes: 15),
          Duration(hours: 1),
          Duration(hours: 1),
          Duration(hours: 1),
        ],
      );
      expect(waitAfterWrongPins(100000), const Duration(hours: 1));
    });

    test('guessing every PIN would take more than a year', () {
      var total = Duration.zero;
      for (var failed = 1; failed <= 10000; failed++) {
        total += waitAfterWrongPins(failed);
      }
      expect(total.inDays, greaterThan(365));
    });
  });

  group('retryAt', () {
    test('no wait while the wrong tries are free', () {
      final settings = AppLockSettings(
        enabled: true,
        failedAttempts: freeWrongPins,
        lastFailureAt: t0,
      );
      expect(settings.retryAt(t0), isNull);
    });

    test('the wait runs from the last wrong PIN and then ends', () {
      final settings = AppLockSettings(
        enabled: true,
        failedAttempts: 5,
        lastFailureAt: t0,
      );
      final at = t0.add(const Duration(seconds: 30));
      expect(settings.retryAt(t0), at);
      expect(settings.retryAt(t0.add(const Duration(seconds: 29))), at);
      expect(settings.retryAt(at), isNull);
      expect(settings.retryAt(t0.add(const Duration(days: 1))), isNull);
    });

    test('a clock set back does not shorten the wait', () {
      final settings = AppLockSettings(
        enabled: true,
        failedAttempts: 6,
        lastFailureAt: t0,
      );
      final earlier = t0.subtract(const Duration(hours: 3));
      expect(
        settings.retryAt(earlier),
        earlier.add(const Duration(minutes: 1)),
      );
    });
  });

  group('lockDue', () {
    bool due(Duration away, AppLockTimeout timeout) =>
        lockDue(awaySince: t0, now: t0.add(away), timeout: timeout);

    test('locks once the app was away for the chosen time', () {
      expect(due(const Duration(seconds: 59), AppLockTimeout.oneMinute), false);
      expect(due(const Duration(minutes: 1), AppLockTimeout.oneMinute), true);
      expect(
        due(
          const Duration(minutes: 4, seconds: 59),
          AppLockTimeout.fiveMinutes,
        ),
        false,
      );
      expect(due(const Duration(minutes: 5), AppLockTimeout.fiveMinutes), true);
      expect(
        due(const Duration(minutes: 14), AppLockTimeout.fifteenMinutes),
        false,
      );
      expect(
        due(const Duration(hours: 9), AppLockTimeout.fifteenMinutes),
        true,
      );
    });

    test('a clock that went backwards while away locks', () {
      expect(
        due(const Duration(seconds: -1), AppLockTimeout.fiveMinutes),
        true,
      );
    });
  });

  group('AppLockSettings storage', () {
    test('a new install has no lock and five minutes', () {
      expect(AppLockSettings.decode(null), AppLockSettings.off);
      expect(AppLockSettings.decode(''), AppLockSettings.off);
      expect(AppLockSettings.off.enabled, isFalse);
      expect(AppLockSettings.off.timeout, AppLockTimeout.fiveMinutes);
    });

    test('every field survives being stored', () {
      final settings = AppLockSettings(
        enabled: true,
        biometric: true,
        timeout: AppLockTimeout.fifteenMinutes,
        failedAttempts: 7,
        lastFailureAt: t0,
      );
      expect(AppLockSettings.decode(settings.encode()), settings);
      expect(
        AppLockSettings.decode(const AppLockSettings().encode()),
        AppLockSettings.off,
      );
    });

    test('a value that cannot be read keeps the app locked', () {
      for (final stored in ['{', '[]', '"on"', '{"timeout":"never"}']) {
        final settings = AppLockSettings.decode(stored);
        expect(settings.enabled, isTrue, reason: stored);
        expect(settings.timeout, AppLockTimeout.fiveMinutes, reason: stored);
      }
    });

    test('clearing the last wrong PIN removes its time', () {
      final settings = AppLockSettings(
        enabled: true,
        failedAttempts: 6,
        lastFailureAt: t0,
      ).copyWith(failedAttempts: 0, clearLastFailure: true);
      expect(settings.lastFailureAt, isNull);
      expect(settings.failedAttempts, 0);
      expect(settings.enabled, isTrue);
    });
  });
}
