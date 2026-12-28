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
}
