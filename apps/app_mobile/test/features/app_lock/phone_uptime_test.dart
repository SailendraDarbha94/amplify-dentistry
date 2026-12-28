import 'dart:io';

import 'package:ampdent_mobile/features/app_lock/phone_uptime.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reads the real clock of the computer the tests run on (Linux or macOS),
/// through the same call as on a phone.
void main() {
  test('the uptime is read and only grows', () async {
    final first = phoneUptime();
    expect(first, isNotNull);
    expect(first, greaterThan(Duration.zero));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final passed = phoneUptime()! - first!;
    expect(passed, greaterThanOrEqualTo(const Duration(milliseconds: 50)));
    expect(passed, lessThan(const Duration(seconds: 30)));
  });

  test('it is the time since the computer was started', () {
    final system = double.parse(
      File('/proc/uptime').readAsStringSync().split(' ').first,
    );
    expect(phoneUptime()!.inMilliseconds / 1000, closeTo(system, 5));
  }, skip: Platform.isLinux ? false : 'only Linux says it in a file');
}
