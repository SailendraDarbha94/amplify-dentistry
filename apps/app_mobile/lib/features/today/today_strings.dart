/// User-facing strings of the Today page that are not in the shared table,
/// kept in one English table like `MobileStrings` so a translation hook can
/// replace it.
library;

/// Today page strings.
abstract final class TodayStrings {
  /// Over the patients under treatment.
  static const String inChair = 'In the chair';

  /// Opens the file of a patient under treatment.
  static const String openFile = 'Open file';

  /// Over the next patient, with the booked time: `Next, 3:00 pm`.
  static String next(String time) => 'Next, $time';

  /// The next patient's main button.
  static const String startVisit = 'Start visit';

  /// Marks the next patient as arrived.
  static const String arrived = 'Arrived';

  /// Opens the phone app on the patient's number.
  static const String call = 'Call';

  /// The same for a patient under 18, whose number is the guardian's.
  static const String callGuardian = 'Call guardian';

  /// When the phone app did not open.
  static const String couldNotCall = 'Could not open the phone app';

  /// No history was ever taken: no allergy shown does not mean none.
  static const String noHistory = 'No medical history yet';

  /// The history is on the phone but could not be read.
  static const String historyUnread = "Can't read medical history";

  /// While the history is being read.
  static const String historyLoading = 'Reading medical history';

  /// `Latex allergy`.
  static String allergy(String substance) =>
      substance.toLowerCase().contains('allerg')
      ? substance
      : '$substance allergy';

  /// `Owes ₹2,400`.
  static String owes(String amount) => 'Owes $amount';

  /// Over the patients after the next one.
  static const String then = 'Then';

  /// Over patients whose time is long past and who were never marked.
  static const String unmarked = 'Did they come?';

  /// Shows the rest of a list that is cut short.
  static String showMore(int count) => 'Show $count more';

  /// In place of the patients still to be seen, once there are none.
  static const String noOneLeft = 'No one left to see today';

  /// Heading over the appointments that need nothing more today: completed,
  /// cancelled, no-show and rescheduled.
  static String doneForToday(int count) => 'Done for today ($count)';

  /// Over what is left to do besides the patients.
  static const String beforeYouClose = 'Before you close';

  /// `1 of 3 done`.
  static String doneOf(int done, int total) => '$done of $total done';

  /// One patient's work with no bill: `Anil Kumar: ₹5,500 not billed`.
  static String notBilled(String patient, String amount) =>
      '$patient: $amount not billed';

  /// The same for several: `3 patients, ₹12,400 not billed`.
  static String patientsNotBilled(int count, String amount) =>
      '$count patients, $amount not billed';

  /// Everything done today is on a bill.
  static const String allBilled = "Today's work is billed";

  /// Title of the list behind [patientsNotBilled].
  static const String notBilledTitle = 'Not billed yet';

  /// `Remind 2 patients for tomorrow`.
  static String remind(int count) => count == 1
      ? 'Remind 1 patient for tomorrow'
      : 'Remind $count patients for tomorrow';

  /// Everyone booked tomorrow has had the reminder.
  static const String allReminded = "Tomorrow's patients are reminded";

  /// The day's payments, not compared with the cash box yet.
  static String takings(String amount) => "Today's $amount not checked";

  /// The day's payments, compared.
  static String takingsChecked(String amount) => "Today's $amount checked";

  /// Button of a line: opens the new bill.
  static const String bill = 'Bill';

  /// Button of a line: opens the page or list behind it.
  static const String open = 'Open';

  /// Button of a line: opens the money check.
  static const String check = 'Check';

  /// The three buttons at the bottom, short for a third of a phone, with
  /// what a screen reader says for them.
  static const String patientShort = 'Patient';

  /// Books an appointment.
  static const String bookShort = 'Book';

  /// Heading of the shortcuts to the clinic's other lists.
  static const String clinicLists = 'Clinic lists';

  /// Heading of the number tiles.
  static const String numbers = 'Clinic numbers';
}
