/// The app lock's PIN: which PINs may be chosen and what is kept of one.
///
/// The phone never stores the PIN itself, only a salted PBKDF2-HMAC-SHA256
/// check value in the device vault (`app_lock_store.dart`). Four digits are
/// few enough to try every one against a stolen check value, so what keeps
/// the PIN safe is the vault (the value never leaves this phone) and the
/// growing wait after wrong tries (`app_lock_settings.dart`); the hashing
/// only keeps the PIN out of sight.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// Digits in a PIN. Short enough to type with a gloved thumb.
const int pinLength = 4;

/// PBKDF2 rounds for a new PIN; a stored value carries its own count.
const int pinHashRounds = 10000;

/// Why a PIN cannot be chosen.
enum PinProblem {
  /// Not exactly [pinLength] digits.
  notFourDigits,

  /// One digit repeated (`0000`) or a straight run (`1234`, `9876`).
  tooEasy,
}

/// Why [pin] cannot be chosen, or null when it can.
PinProblem? pinProblem(String pin) {
  if (pin.length != pinLength || !RegExp(r'^[0-9]+$').hasMatch(pin)) {
    return PinProblem.notFourDigits;
  }
  final digits = [for (final unit in pin.codeUnits) unit - 0x30];
  final steps = {
    for (var i = 1; i < digits.length; i++) digits[i] - digits[i - 1],
  };
  if (steps.length == 1 && const {0, 1, -1}.contains(steps.single)) {
    return PinProblem.tooEasy;
  }
  return null;
}

/// What the vault keeps of a PIN: enough to check one, not to read it.
@immutable
class PinSecret {
  /// Creates a secret from its parts.
  const PinSecret({
    required this.salt,
    required this.hash,
    required this.rounds,
  });

  /// The secret of [pin], under a fresh random salt.
  factory PinSecret.of(
    String pin, {
    Random? random,
    int rounds = pinHashRounds,
  }) {
    final source = random ?? Random.secure();
    final salt = [for (var i = 0; i < 16; i++) source.nextInt(256)];
    return PinSecret(
      salt: salt,
      hash: pbkdf2HmacSha256(utf8.encode(pin), salt, rounds),
      rounds: rounds,
    );
  }

  /// Random bytes mixed into the hash.
  final List<int> salt;

  /// PBKDF2-HMAC-SHA256 of the PIN.
  final List<int> hash;

  /// PBKDF2 rounds [hash] was made with.
  final int rounds;

  /// Whether [pin] is the PIN this secret was made from. Compares every
  /// byte, whatever the first difference.
  bool matches(String pin) {
    final candidate = pbkdf2HmacSha256(utf8.encode(pin), salt, rounds);
    if (candidate.length != hash.length) return false;
    var difference = 0;
    for (var i = 0; i < hash.length; i++) {
      difference |= candidate[i] ^ hash[i];
    }
    return difference == 0;
  }

  /// The vault's text for this secret.
  String encode() => jsonEncode({
    'v': 1,
    'salt': base64Encode(salt),
    'hash': base64Encode(hash),
    'rounds': rounds,
  });

  /// The secret in [stored], or null when there is none or it cannot be
  /// read (which the lock treats as a PIN this phone no longer has).
  static PinSecret? decode(String? stored) {
    if (stored == null || stored.isEmpty) return null;
    try {
      final json = jsonDecode(stored);
      if (json is! Map || json['v'] != 1) return null;
      final salt = json['salt'];
      final hash = json['hash'];
      final rounds = json['rounds'];
      if (salt is! String || hash is! String || rounds is! int || rounds < 1) {
        return null;
      }
      final secret = PinSecret(
        salt: base64Decode(salt),
        hash: base64Decode(hash),
        rounds: rounds,
      );
      return secret.hash.length == 32 ? secret : null;
    } on FormatException {
      return null;
    }
  }
}

/// PBKDF2 (RFC 8018) with HMAC-SHA256, one 32-byte block.
List<int> pbkdf2HmacSha256(List<int> password, List<int> salt, int rounds) {
  assert(rounds > 0, 'at least one round');
  final hmac = Hmac(sha256, password);
  var block = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
  final result = Uint8List.fromList(block);
  for (var round = 1; round < rounds; round++) {
    block = hmac.convert(block).bytes;
    for (var i = 0; i < result.length; i++) {
      result[i] ^= block[i];
    }
  }
  return result;
}
