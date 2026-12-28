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

  /// [clock] after [t0] by the phone's date and time, [up] after it by the
  /// time the phone has been on (which was an hour at [t0]).
  LockMoment at(Duration clock, [Duration? up]) => LockMoment(
    t0.add(clock),
    uptime: up == null ? null : const Duration(hours: 1) + up,
  );

  group('waitLeft', () {
    AppLockSettings after(int wrongPins, LockMoment last) => AppLockSettings(
      enabled: true,
      failedAttempts: wrongPins,
      lastFailure: last,
    );

    test('no wait while the wrong tries are free', () {
      final settings = after(freeWrongPins, at(Duration.zero, Duration.zero));
      expect(
        settings.waitLeft(at(Duration.zero, Duration.zero)),
        Duration.zero,
      );
    });

    test('the wait runs from the last wrong PIN and then ends', () {
      for (final uptime in [true, false]) {
        LockMoment passed(Duration d) => at(d, uptime ? d : null);
        final settings = after(5, passed(Duration.zero));
        expect(
          settings.waitLeft(passed(const Duration(seconds: 29))),
          const Duration(seconds: 1),
        );
        expect(
          settings.waitLeft(passed(const Duration(seconds: 30))),
          Duration.zero,
        );
        expect(
          settings.waitLeft(passed(const Duration(days: 1))),
          Duration.zero,
        );
      }
    });

    test("the phone's date and time do not count", () {
      final settings = after(6, at(Duration.zero, Duration.zero));
      for (final moved in const [Duration(days: 9), Duration(days: -9)]) {
        final now = at(moved, const Duration(seconds: 10));
        expect(settings.waitLeft(now), const Duration(seconds: 50));
        expect(settings.waitStartLost(now), isFalse);
      }
    });

    test('a start that cannot be told means the whole wait', () {
      final restarted = after(6, at(Duration.zero, Duration.zero));
      final now = at(const Duration(hours: 5), const Duration(minutes: -50));
      expect(restarted.waitLeft(now), const Duration(minutes: 1));
      expect(restarted.waitStartLost(now), isTrue);

      final noUptime = after(6, at(Duration.zero));
      final earlier = at(const Duration(hours: -3));
      expect(noUptime.waitLeft(earlier), const Duration(minutes: 1));
      expect(noUptime.waitStartLost(earlier), isTrue);
    });
  });

  group('lockDue', () {
    bool due(Duration away, AppLockTimeout timeout, {Duration? up}) => lockDue(
      awaySince: at(Duration.zero, up == null ? null : Duration.zero),
      now: at(away, up),
      timeout: timeout,
    );

    test('locks once the app was away for the chosen time', () {
      const one = AppLockTimeout.oneMinute;
      const five = AppLockTimeout.fiveMinutes;
      const fifteen = AppLockTimeout.fifteenMinutes;
      expect(due(const Duration(seconds: 59), one), false);
      expect(due(const Duration(minutes: 1), one), true);
      expect(due(const Duration(minutes: 4, seconds: 59), five), false);
      expect(due(const Duration(minutes: 5), five), true);
      expect(due(const Duration(minutes: 14), fifteen), false);
      expect(due(const Duration(hours: 9), fifteen), true);
    });

    test('the time the phone has been on decides, not its clock', () {
      const five = AppLockTimeout.fiveMinutes;
      const six = Duration(minutes: 6);
      expect(due(const Duration(minutes: 1), five, up: six), true);
      expect(due(const Duration(minutes: -30), five, up: six), true);
      expect(due(const Duration(hours: 3), five, up: Duration.zero), false);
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
        lastFailure: at(Duration.zero, Duration.zero),
      );
      expect(AppLockSettings.decode(settings.encode()), settings);
      expect(
        AppLockSettings.decode(const AppLockSettings().encode()),
        AppLockSettings.off,
      );
    });

    test('a wait stored by a build before the uptime is still read', () {
      final settings = AppLockSettings.decode(
        '{"enabled":true,"failedAttempts":6,'
        '"lastFailureAt":"${t0.toIso8601String()}"}',
      );
      expect(settings.lastFailure, LockMoment(t0));
      expect(
        settings.waitLeft(at(const Duration(seconds: 20), Duration.zero)),
        const Duration(seconds: 40),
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
        lastFailure: at(Duration.zero, Duration.zero),
      ).copyWith(failedAttempts: 0, clearLastFailure: true);
      expect(settings.lastFailure, isNull);
      expect(settings.failedAttempts, 0);
      expect(settings.enabled, isTrue);
    });
  });
}
