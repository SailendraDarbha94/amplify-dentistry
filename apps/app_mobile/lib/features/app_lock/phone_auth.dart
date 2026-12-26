/// What the phone itself can vouch for: a fingerprint or face it knows, and
/// its own screen lock. The app lock uses the first as a quicker way in than
/// the PIN, and the second to reset a forgotten PIN.
///
/// The real one is the `local_auth` plugin (Android `BiometricPrompt`, iOS
/// `LocalAuthentication`); tests supply a fake.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:local_auth/local_auth.dart';

/// How a question to the phone ended.
enum PhoneAuthResult {
  /// The phone recognised the person.
  passed,

  /// The person cancelled, or was not recognised.
  notPassed,

  /// The phone has nothing to ask with: no fingerprint or face enrolled, or
  /// (for the screen lock) no PIN, pattern or password set.
  notSetUp,

  /// The phone could not ask right now (too many tries, a sensor fault).
  unavailable,
}

/// The phone's own checks.
abstract class PhoneAuth {
  /// Whether the phone has a screen lock of its own: a PIN, pattern or
  /// password (a fingerprint or face needs one of them). False when the
  /// phone could not say.
  Future<bool> hasScreenLock();

  /// Whether a fingerprint or face is enrolled and can be asked for.
  Future<bool> hasBiometrics();

  /// Asks for a fingerprint or face only, showing [reason].
  Future<PhoneAuthResult> biometric(String reason);

  /// Asks for the phone's screen lock, showing [reason]: its PIN, pattern or
  /// password, or a fingerprint or face where the phone accepts one for it.
  Future<PhoneAuthResult> screenLock(String reason);
}

/// [PhoneAuth] over the `local_auth` plugin.
class LocalPhoneAuth implements PhoneAuth {
  /// Creates the checks over [auth].
  LocalPhoneAuth([LocalAuthentication? auth])
    : _auth = auth ?? LocalAuthentication();

  static const Logger _log = Logger('app-lock');

  final LocalAuthentication _auth;

  @override
  Future<bool> hasScreenLock() async {
    try {
      // Android: the keyguard is secure. iOS: a passcode is set.
      return await _auth.isDeviceSupported();
    } on Object catch (e) {
      _log.warning('could not ask about the screen lock (${e.runtimeType})');
      return false;
    }
  }

  @override
  Future<bool> hasBiometrics() async {
    try {
      return (await _auth.getAvailableBiometrics()).isNotEmpty;
    } on Object catch (e) {
      _log.warning('could not list biometrics (${e.runtimeType})');
      return false;
    }
  }

  @override
  Future<PhoneAuthResult> biometric(String reason) =>
      _ask(reason, biometricOnly: true);

  @override
  Future<PhoneAuthResult> screenLock(String reason) =>
      _ask(reason, biometricOnly: false);

  Future<PhoneAuthResult> _ask(
    String reason, {
    required bool biometricOnly,
  }) async {
    try {
      final passed = await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: biometricOnly,
      );
      return passed ? PhoneAuthResult.passed : PhoneAuthResult.notPassed;
    } on LocalAuthException catch (e) {
      return switch (e.code) {
        LocalAuthExceptionCode.userCanceled ||
        LocalAuthExceptionCode.systemCanceled ||
        LocalAuthExceptionCode.timeout ||
        LocalAuthExceptionCode.userRequestedFallback ||
        LocalAuthExceptionCode.authInProgress => PhoneAuthResult.notPassed,
        LocalAuthExceptionCode.noCredentialsSet ||
        LocalAuthExceptionCode.noBiometricsEnrolled ||
        LocalAuthExceptionCode.noBiometricHardware => PhoneAuthResult.notSetUp,
        _ => _unavailable(e.code.name),
      };
    } on Object catch (e) {
      return _unavailable(e.runtimeType.toString());
    }
  }

  PhoneAuthResult _unavailable(String why) {
    _log.warning('the phone could not ask ($why)');
    return PhoneAuthResult.unavailable;
  }
}
