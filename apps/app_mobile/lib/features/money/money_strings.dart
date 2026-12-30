/// Copy of the Money page, kept together for the translation hook.
abstract final class MoneyStrings {
  static const String title = 'Money';
  static const String moreDescription = "The day's takings and who owes";
  static const String takings = 'Takings';
  static const String dues = 'Dues';
  static const String day = 'Day';
  static const String month = 'Month';
  static const String earlier = 'Earlier';
  static const String later = 'Later';
  static const String total = 'Total';
  static const String payments = 'Payments';
  static const String noPayments = 'No payments recorded';
  static const String noDues = 'Nobody owes the clinic';
  static const String totalOwed = 'Total owed';
  static const String unknownPatient = 'Patient';
  static const String call = 'Call';
  static const String couldNotCall = 'Could not open the phone app';

  /// Under the day's total.
  static const String takingsNote =
      'Payments recorded in the app, less refunds. Expenses are not included.';

  /// `₹500 refunded`.
  static String refunded(String amount) => '$amount refunded';

  /// `3 patients`.
  static String patients(int n) => n == 1 ? '1 patient' : '$n patients';

  /// `2 unpaid bills, oldest 45 days`.
  static String openBills(int n, int days) {
    final bills = n == 1 ? '1 unpaid bill' : '$n unpaid bills';
    final age = days < 1 ? 'today' : '$days ${days == 1 ? 'day' : 'days'}';
    return n == 1
        ? '$bills, $age${days < 1 ? '' : ' old'}'
        : '$bills, oldest $age';
  }

  /// A balance with no unpaid bill behind it (a correction, say).
  static const String onAccount = 'On account';

  /// `Takings of Sun 18 Oct`.
  static String checkTitle(String day) => 'Takings of $day';

  /// Under it: what to do with the figures.
  static const String checkHint =
      'Count the cash and look at the UPI and card totals in your bank app.';

  /// Records that the figures agree.
  static const String checkOk = 'It matches';

  /// Opens the Money page, to look for the difference.
  static const String checkPayments = 'See every payment';

  static const String sendToAccountant = 'Send to accountant';
  static const String sendFiles = 'Send files';

  /// `Send December 2026 to the accountant?`.
  static String sendMonth(String month) => 'Send $month to the accountant?';

  /// `Nothing to send for December 2026`.
  static String nothingToSend(String month) => 'Nothing to send for $month';

  /// `Smile Dental: bills and payments, December 2026`.
  static String accountsTitle(String clinic, String month) =>
      '${clinic.isEmpty ? '' : '$clinic: '}bills and payments, $month';

  /// What the files hold. [unnumbered] bills still wait for their final
  /// number, and a [monthRunning] is not complete yet.
  static String accountantMessage({
    required int unnumbered,
    required bool monthRunning,
  }) => [
    'Two spreadsheet files, bills and payments. They show patient numbers, '
        'not names or treatments.',
    'Sync every phone that takes payments first, or theirs are missing.',
    if (monthRunning) 'This month is not over yet.',
    if (unnumbered > 0)
      '${unnumbered == 1 ? '1 bill has' : '$unnumbered bills have'} no final '
          'number yet. Sync first, then send.',
  ].join('\n\n');
}
