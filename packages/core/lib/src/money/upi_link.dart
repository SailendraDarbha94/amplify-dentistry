import 'money.dart';

/// The `upi://pay` link a patient's UPI app reads from a QR code to pay
/// [amount] to the clinic's UPI id ([vpa]): payee address (`pa`) and name
/// (`pn`), the amount in rupees with two decimals (`am`), `cu=INR`, and an
/// optional [note] (`tn`, the invoice number) that the payer's app shows
/// with the payment.
///
/// It is written the way UPI apps write their own QR codes: the `@` of the
/// UPI id stays as it is and a space is `%20`, never `+`, which an app that
/// does not decode form encoding shows literally. It carries no merchant
/// field (`mc`, `tr`, `sign`): the id is whatever the clinic typed, usually
/// the one of a savings or current account, and the payment is not
/// confirmed to the app, so whoever takes it records it.
///
/// Throws [ArgumentError] for a blank [vpa] or an [amount] that is not
/// positive: a QR for nothing must never be shown.
String upiPayLink({
  required String vpa,
  required String payeeName,
  required Money amount,
  String? note,
}) {
  final address = vpa.trim();
  if (address.isEmpty) {
    throw ArgumentError.value(vpa, 'vpa', 'A UPI id is required');
  }
  if (amount <= const Money.zero()) {
    throw ArgumentError.value(amount, 'amount', 'Must be positive');
  }
  final name = payeeName.trim();
  final text = note?.trim() ?? '';
  final fields = <String, String>{
    'pa': Uri.encodeComponent(address).replaceAll('%40', '@'),
    if (name.isNotEmpty) 'pn': Uri.encodeComponent(name),
    'am':
        '${amount.wholeRupees}.'
        '${amount.fractionPaise.toString().padLeft(2, '0')}',
    'cu': 'INR',
    if (text.isNotEmpty) 'tn': Uri.encodeComponent(text),
  };
  return 'upi://pay?${[for (final f in fields.entries) '${f.key}=${f.value}'].join('&')}';
}

/// Whether [vpa] holds a UPI id to pay to (not null and not blank).
bool hasUpiId(String? vpa) => vpa != null && vpa.trim().isNotEmpty;
