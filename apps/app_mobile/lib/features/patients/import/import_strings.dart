import 'import_field.dart';

/// Copy of the "Bring in old patients" page, kept together for the
/// translation hook.
abstract final class ImportStrings {
  static const String title = 'Bring in old patients';
  static const String howTitle = 'From Excel or Google Sheets';
  static const String howSteps =
      '1. Open the list on this phone.\n'
      '2. Select every row, with the headings, and copy.\n'
      '3. Come back here and tap Paste list.';
  static const String howNeeds =
      'Each patient needs a name and a mobile number. A paper register has '
      'to be typed into a sheet first.';
  static const String paste = 'Paste list';
  static const String pasteAgain = 'Paste another list';
  static const String nothingPasted =
      'No patients found. Copy the rows in the sheet first, then paste.';
  static const String columnsTitle = 'What each column holds';
  static const String columnsHint = 'Change any that are wrong';
  static const String notUsed = 'Not used';
  static const String checkTitle = 'Check before saving';
  static const String needNameAndMobile =
      'Choose the columns with the name and the mobile number.';
  static const String agesFromToday =
      'Ages count from today, because no column has the first visit.';
  static const String skippedTitle = 'Rows that stay out';
  static const String skippedHint =
      'Correct them in the sheet and paste it again. Patients who are '
      'already here are not added twice.';
  static const String leftOutTitle = 'Details left out';
  static const String leftOutHint =
      'These patients come in without the detail shown.';
  static const String noName = 'no name';
  static const String noMobile = 'no 10-digit mobile number';
  static const String confirm = 'Bring in';

  /// `Old file number: 123`, the first line of the notes.
  static String oldNumber(String number) => 'Old file number: $number';

  /// Why old dues are on a patient's account.
  static const String duesReason = 'Owed before the clinic used this app';

  /// `age "abc"`.
  static String unread(ImportField field, String text) =>
      '${field.label.toLowerCase()} "$text"';

  /// `1 patient` or `412 patients`.
  static String patients(int n) => n == 1 ? '1 patient' : '$n patients';

  /// Button under the check.
  static String bringIn(int n) => 'Bring in ${patients(n)}';

  /// Rows not added again.
  static String alreadyHere(int n) => n == 1
      ? '1 row is already here and is not added again.'
      : '$n rows are already here and are not added again.';

  /// Patients with no age.
  static String withoutAge(int n) =>
      '${patients(n)} with no age. Add it before a consent or a message.';

  /// Children with no guardian.
  static String withoutGuardian(int n) => n == 1
      ? "1 child needs a guardian's name and mobile before a consent."
      : "$n children need a guardian's name and mobile before a consent.";

  /// Old dues that go on the accounts.
  static String dues(String amount) =>
      "$amount of old dues goes on the patients' accounts.";

  /// Row number, name and what is wrong.
  static String row(int number, String who, String text) =>
      'Row $number${who.isEmpty ? '' : ', $who'}: $text';

  /// `and 12 more`.
  static String more(int n) => 'and $n more';

  /// Asked before anything is saved.
  static const String confirmMessage = 'There is no undo for the whole list.';

  /// A list is not consent.
  static const String noConsent =
      'Nobody is marked as agreeing to messages. Ask each patient at their '
      'next visit.';

  /// `Saved 50 of 412`.
  static String progress(int done, int all) => 'Saved $done of $all';

  /// After the last one.
  static String done(int n) => '${patients(n)} brought in';

  /// When saving stopped part of the way.
  static String stopped(int done, int all) =>
      'Stopped after $done of $all. Tap Bring in to go on with the rest.';

  /// Dues in rows that are not added again.
  static String duesNotAdded(String amount) =>
      'The old dues in those rows ($amount) are not added again either.';

  /// Shown to staff who can't see accounts.
  static const String duesNeedRole =
      'Old dues can only be brought in by the owner or reception.';

  static const String sharedTitle = 'Same mobile as someone here';
  static const String sharedHint =
      'They come in as new patients. Fine for a family. If it is one person '
      'under two spellings, correct the name in the sheet and paste again.';

  /// `same mobile as Asha Rao`.
  static String sameMobileAs(String name) => 'same mobile as $name';

  /// When saving stopped after the page was closed.
  static String stoppedAway(int done, int all) =>
      'Old patients: stopped after $done of $all. Paste the same list again '
      'to go on.';

  /// On a page opened while an earlier list is still being saved.
  static const String stillSaving = 'Another list is still being saved.';
}
