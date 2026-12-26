import 'dart:convert';
import 'dart:math';

import 'package:ampdent_mobile/features/app_lock/pin_code.dart';
import 'package:flutter_test/flutter_test.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('pinProblem', () {
    test('a PIN is exactly four digits', () {
      for (final pin in ['', '123', '12345', '12a4', '१२३४', ' 123', '12.4']) {
        expect(pinProblem(pin), PinProblem.notFourDigits, reason: '"$pin"');
      }
    });

    test('one repeated digit and straight runs are too easy', () {
      for (final pin in ['0000', '7777', '1234', '0123', '6789', '4321']) {
        expect(pinProblem(pin), PinProblem.tooEasy, reason: pin);
      }
    });

    test('anything else may be chosen', () {
      for (final pin in ['2580', '1357', '0852', '1123', '9870', '1212']) {
        expect(pinProblem(pin), isNull, reason: pin);
      }
    });
  });

  group('pbkdf2HmacSha256', () {
    // The published PBKDF2-HMAC-SHA256 test vectors for "password" / "salt".
    const vectors = {
      1: '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      2: 'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
      4096: 'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
    };

    for (final MapEntry(key: rounds, value: expected) in vectors.entries) {
      test('matches the published vector for $rounds rounds', () {
        final key = pbkdf2HmacSha256(
          utf8.encode('password'),
          utf8.encode('salt'),
          rounds,
        );
        expect(_hex(key), expected);
      });
    }
  });

  group('PinSecret', () {
    test('matches its own PIN and no other', () {
      final secret = PinSecret.of('2580', rounds: 3);
      expect(secret.matches('2580'), isTrue);
      expect(secret.matches('2581'), isFalse);
      expect(secret.matches(''), isFalse);
    });

    test('the same PIN gives a different secret each time', () {
      final a = PinSecret.of('2580', rounds: 3);
      final b = PinSecret.of('2580', rounds: 3);
      expect(a.salt, hasLength(16));
      expect(a.salt, isNot(b.salt));
      expect(a.hash, isNot(b.hash));
    });

    test('what the vault keeps does not contain the PIN', () {
      final stored = PinSecret.of(
        '2580',
        random: Random(1),
        rounds: 3,
      ).encode();
      expect(stored, isNot(contains('2580')));
      final json = jsonDecode(stored) as Map<String, Object?>;
      expect(json.keys, unorderedEquals(['v', 'salt', 'hash', 'rounds']));
    });

    test('survives the vault, with the rounds it was made with', () {
      final stored = PinSecret.of('2580', rounds: 7).encode();
      final secret = PinSecret.decode(stored)!;
      expect(secret.rounds, 7);
      expect(secret.matches('2580'), isTrue);
      expect(secret.matches('0852'), isFalse);
    });

    test('a new PIN is hashed with the full number of rounds', () {
      expect(PinSecret.of('2580').rounds, pinHashRounds);
      expect(pinHashRounds, greaterThanOrEqualTo(10000));
    });

    test('nothing, damage or another version reads as no secret', () {
      final good = jsonDecode(
        PinSecret.of('2580', rounds: 3).encode(),
      ) as Map<String, Object?>;
      for (final stored in [
        null,
        '',
        'not json',
        '[]',
        '"2580"',
        jsonEncode({...good, 'v': 2}),
        jsonEncode({...good, 'rounds': 0}),
        jsonEncode({...good, 'hash': 'AAAA'}),
        jsonEncode({...good, 'salt': 5}),
        jsonEncode({...good, 'hash': '***'}),
      ]) {
        expect(PinSecret.decode(stored), isNull, reason: '$stored');
      }
    });
  });
}
