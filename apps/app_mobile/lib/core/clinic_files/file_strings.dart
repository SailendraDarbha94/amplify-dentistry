import 'clinic_file_backup.dart';
import 'remote_file_store.dart';

/// Words about the copies of photos, signatures and licence scans.
abstract final class FileStrings {
  /// Label on the account page.
  static const String title = 'Photos and signatures';

  /// Before the first look.
  static const String checking = 'Checking';

  /// Nothing waits.
  static const String allCopied = 'All copied from this phone';

  /// Shown on a photo that another phone took.
  static const String notHere = 'Not on this phone';

  /// While a photo comes down.
  static const String fetching = 'Getting this photo';

  /// Retry button.
  static const String tryAgain = 'Try again';

  /// A copy is on its way.
  static String copying(int position, int total) =>
      'Copying $position of $total';

  /// Files still only on this phone.
  static String waiting(int n) =>
      n == 1 ? '1 only on this phone' : '$n only on this phone';

  /// Photo copies are switched off in this build.
  static String photosKeptHere(int n) => n == 1
      ? '1 photo is only on this phone. Photo copies are off.'
      : '$n photos are only on this phone. Photo copies are off.';

  /// Files the storage will not take.
  static String refused(int n) =>
      n == 1 ? '1 file could not be copied' : '$n files could not be copied';

  /// Under [refused].
  static const String refusedHelp = 'It stays on this phone. Tap to try again.';

  /// Why the copies stopped, for the account page; null when the next sync
  /// goes on by itself.
  static String? stopped(FileTransferFailure? failure) => switch (failure) {
    FileTransferFailure.overPlan =>
      'The clinic account is over its storage plan, so copies have '
          'stopped. Contact support.',
    FileTransferFailure.noAccess =>
      'This account may not copy files for this clinic.',
    _ => null,
  };

  /// Why a photo cannot be shown.
  static String whyNotHere(FileFetchOutcome outcome) => switch (outcome) {
    FileFetchOutcome.notCopiedYet =>
      'This photo is still only on the phone that took it. Open the app on '
          'that phone while it is online.',
    FileFetchOutcome.damaged =>
      'The copy of this photo does not match its record, so it is not '
          'shown. Look on the phone that took it.',
    FileFetchOutcome.unreachable || FileFetchOutcome.here =>
      'This photo was taken on another phone. Connect to the internet to '
          'see it.',
  };
}
