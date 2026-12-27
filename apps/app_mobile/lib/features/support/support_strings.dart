/// Strings of the contact page, kept in one English table so a translation
/// hook can replace it (see `MobileStrings`).
library;

/// Text of the contact page and of the links that lead to it.
abstract final class SupportStrings {
  /// Page title, More entry and tooltip of the help button.
  static const String contactUs = 'Contact us';

  /// Under the More entry.
  static const String moreDescription = 'Ask a question or report a problem';

  /// Opening line of the page.
  static const String intro =
      'Ask a question, report a problem, or tell us what would make the app '
      'work better in your clinic.';

  /// Reminder above the contact options.
  static const String noPatientDetails =
      'Leave patient names, phone numbers and photos out of your message. '
      'Tell us what you were doing and what happened.';

  /// Card title over the contact options.
  static const String waysToReachUs = 'Write or call';

  /// Contact options.
  static const String whatsapp = 'WhatsApp';
  static const String email = 'Email';
  static const String call = 'Call';

  /// Tooltip of the copy button beside a contact option.
  static String copy(String what) => 'Copy $what';

  /// Snackbar after a copy.
  static String copied(String what) => '$what copied';

  /// Snackbar when the phone has no app for a contact option.
  static String couldNotOpen(String app, String address) =>
      'Could not open $app. Reach us at $address.';

  /// Card shown when the build names no contact details.
  static const String notSetTitle = 'Contact details are not in this build';
  static const String notSetBody =
      'Build the app with SUPPORT_WHATSAPP, SUPPORT_EMAIL or SUPPORT_PHONE '
      'in env.json. See apps/app_mobile/README.md, "Contact page".';

  /// Subject of an email started from the page.
  static String emailSubject(String appName) => '$appName: question';

  /// What a message started from the page begins with.
  static String messageOpening(String appName, String version, String system) =>
      '$appName $version ($system)\n\n';

  /// Card about the app itself.
  static const String aboutThisApp = 'This app';
  static String version(String version) => 'Version $version';
  static const String copyAppDetails = 'Copy app details';
  static const String appDetails = 'App details';

  /// Card about error reports.
  static const String errorReports = 'Error reports';
  static const String errorReportsBody =
      'When something in the app fails, it saves a short technical report: '
      'the kind of error, where in the app it happened, the app version and '
      "this phone's system version. A report never holds a patient's "
      'details or anything typed into the app. Reports reach us when this '
      'phone is signed in and online.';

  /// Under [errorReportsBody] in a build that reports nothing.
  static const String errorReportsOff = 'Off in this build.';

  /// Under [errorReportsBody]: how many reports wait on the phone.
  static String reportsWaiting(int count) => switch (count) {
    0 => 'No report is waiting on this phone.',
    1 => '1 report is waiting to be sent.',
    _ => '$count reports are waiting to be sent.',
  };
}
