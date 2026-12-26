/// User-facing strings of the app lock, kept in one English table like
/// `MobileStrings` so a translation hook can replace it.
library;

import 'app_lock_settings.dart';
import 'pin_code.dart';

/// App lock strings.
abstract final class AppLockStrings {
  /// Feature name: the settings entry and page title.
  static const String name = 'App lock';

  /// Settings entry subtitle.
  static String summary({required bool enabled, required bool biometric}) =>
      !enabled
      ? 'Off: anyone holding this phone can open the records'
      : biometric
      ? 'On: PIN, fingerprint or face'
      : 'On: PIN';

  /// What the lock is, on the settings page while it is off.
  static const String intro =
      'Ask for a 4-digit PIN when the app is opened, and again after it has '
      'been out of sight for a while. The lock is for this phone only; each '
      'phone of the clinic sets its own.';

  /// What happens to a forgotten PIN, on the settings page.
  static const String forgotNote =
      "A forgotten PIN is reset with this phone's own screen lock. Nothing "
      'on the phone is deleted, also not after wrong tries.';

  /// Turning the lock on, on a phone with no screen lock of its own.
  static const String needsScreenLock =
      'Set a screen lock on this phone first (a PIN, pattern or password, '
      "in the phone's settings). The app lock uses it to reset a forgotten "
      'PIN.';

  /// Settings page, lock on, when the phone has lost its screen lock.
  static const String noScreenLockNow =
      'This phone has no screen lock now. Set one again: without it a '
      'forgotten PIN cannot be reset, and anyone can set one and then '
      'reset the PIN.';

  /// What the lock leaves alone, on the settings page.
  static const String dictationNote =
      'The lock never stops a dictation: the microphone, what was heard and '
      'the draft carry on behind the lock screen.';

  /// Button that starts choosing a PIN.
  static const String turnOn = 'Turn on app lock';

  /// Settings row that removes the lock.
  static const String turnOff = 'Turn off app lock';

  /// Settings row that changes the PIN.
  static const String changePin = 'Change PIN';

  /// Settings row that locks the app at once.
  static const String lockNow = 'Lock now';

  /// Settings switch for fingerprint or face.
  static const String biometric = 'Unlock with fingerprint or face';

  /// Under [biometric] when the phone has none enrolled.
  static const String biometricNotSetUp =
      "Set up a fingerprint or face in the phone's settings first";

  /// Under [biometric] when the phone has one.
  static const String biometricHint =
      'The PIN still works, for gloves and wet hands';

  /// Snackbar when the phone could not confirm a fingerprint or face.
  static const String biometricNotConfirmed =
      'The phone did not confirm a fingerprint or face, so this stays off.';

  /// Heading over the timeout choices.
  static const String timeoutHeading = 'Lock after the app is out of sight for';

  /// One timeout choice.
  static String timeoutLabel(AppLockTimeout timeout) => switch (timeout) {
    AppLockTimeout.oneMinute => '1 minute',
    AppLockTimeout.fiveMinutes => '5 minutes',
    AppLockTimeout.fifteenMinutes => '15 minutes',
  };

  /// Under the timeout choices.
  static const String timeoutNote =
      'It always locks when the app is closed and opened again.';

  /// Snackbars after a change.
  static const String turnedOn = 'App lock is on';
  static const String turnedOff = 'App lock is off';
  static const String pinChanged = 'PIN changed';

  /// Lock screen and PIN page titles.
  static const String enterPin = 'Enter PIN';
  static const String enterCurrentPin = 'Enter the current PIN';
  static const String enterPinToTurnOff = 'Enter the PIN to turn the lock off';
  static const String choosePin = 'Choose a 4-digit PIN';
  static const String chooseNewPin = 'Choose a new 4-digit PIN';
  static const String repeatPin = 'Enter it again';

  /// Under the dots after a wrong PIN.
  static String wrongPin(int triesBeforeWait) => triesBeforeWait > 1
      ? 'Wrong PIN. $triesBeforeWait tries left before a wait.'
      : triesBeforeWait == 1
      ? 'Wrong PIN. 1 try left before a wait.'
      : 'Wrong PIN.';

  /// Under the dots while a wait runs.
  static String tryAgainIn(Duration wait) {
    final seconds = wait.inSeconds < 1 ? 1 : wait.inSeconds;
    if (seconds < 60) return 'Too many wrong PINs. Try again in $seconds s.';
    final minutes = (seconds / 60).ceil();
    return 'Too many wrong PINs. Try again in $minutes min.';
  }

  /// The vault could not be read.
  static const String pinNotChecked =
      'Could not check the PIN on this phone. Try again.';

  /// The vault could not be written.
  static const String pinNotSaved =
      'Could not save the PIN on this phone. Try again.';

  /// The two entries of a new PIN differ.
  static const String pinsDiffer = 'The two PINs differ. Start again.';

  /// Why a PIN cannot be chosen.
  static String problem(PinProblem problem) => switch (problem) {
    PinProblem.notFourDigits => 'A PIN is 4 digits.',
    PinProblem.tooEasy =>
      'Too easy to guess. Avoid one repeated digit and runs like 1234.',
  };

  /// Lock screen buttons.
  static const String useBiometric = 'Use fingerprint or face';
  static const String forgotPin = 'Forgot PIN?';
  static const String back = 'Back';

  /// Lock screen: the fingerprint or face check could not run.
  static const String biometricUnavailable =
      'Fingerprint or face is not available right now. Enter the PIN.';

  /// Forgot-PIN panel.
  static const String resetTitle = 'Reset the PIN';
  static const String resetBody =
      "Unlock with this phone's own screen lock, then choose a new PIN. "
      'Nothing on the phone is deleted.';
  static const String resetAction = "Use the phone's screen lock";

  /// Forgot-PIN panel when this phone no longer has the PIN's check value.
  static const String pinLost =
      'This phone no longer has the PIN (this can follow a phone update or '
      "a restore). Unlock with the phone's own screen lock, then choose a "
      'new PIN. Nothing on the phone is deleted.';

  /// PIN page in Settings when this phone no longer has the PIN's check
  /// value.
  static const String pinLostHere =
      'This phone no longer has the PIN, so it cannot be checked here. Use '
      'Lock now, then "Forgot PIN?" to choose a new one.';

  /// Forgot-PIN panel: the phone has no screen lock.
  static const String noScreenLock =
      'This phone has no screen lock. Set a PIN, pattern or password in the '
      "phone's settings, then come back here.";

  /// Forgot-PIN panel: the phone could not ask.
  static const String screenLockUnavailable =
      'The phone could not ask for its screen lock right now. Try again in '
      'a moment.';

  /// Reasons the phone shows in its own prompt.
  static const String unlockReason = 'Unlock Amplify Dentistry';
  static const String enableBiometricReason =
      'Confirm to unlock Amplify Dentistry this way';
  static const String resetReason =
      'Confirm it is you to reset the Amplify Dentistry PIN';

  /// Audit log reasons.
  static const String auditTurnedOn = 'App lock turned on';
  static const String auditTurnedOff = 'App lock turned off';
  static const String auditPinChanged = 'App lock PIN changed';
  static const String auditPinReset =
      "App lock PIN reset with the phone's screen lock";
  static const String auditBiometricOn = 'Fingerprint or face unlock turned on';
  static const String auditBiometricOff =
      'Fingerprint or face unlock turned off';
}
