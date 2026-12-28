/// The two files a clinic hands its accountant for a month, as CSV text:
/// bills (one row per bill, code and rate) and payments. Every amount
/// column adds up as it stands: a cancelled bill comes back with minus
/// amounts on the day it was cancelled, and a refund is a minus payment.
///
/// Patients appear by number only, and treatments not at all. The
/// accountant needs neither a name nor what was done, and both would be
/// health data once they leave the clinic.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/features/billing/billing_strings.dart';
import 'package:ampdent_mobile/features/export/audit_filters.dart'
    show csvEscape;

/// Column headers of [billsCsv].
const List<String> billsCsvHeaders = [
  'Date',
  'Entry',
  'Bill number',
  'Document',
  'Patient number',
  'Supply',
  'SAC/HSN',
  'GST %',
  'Amount before discount',
  'Discount',
  'Value before GST',
  'GST',
  'Total',
];

/// Column headers of [paymentsCsv].
const List<String> paymentsCsvHeaders = [
  'Date',
  'Entry',
  'Bill number',
  'Patient number',
  'Method',
  'Reference',
  'Amount',
];

/// Bills issued and cancelled, by day.
String billsCsv(AccountsExportBundle accounts) {
  final entries = [
    for (final i in accounts.issued) (invoice: i, at: i.issuedAt, sign: 1),
    for (final c in accounts.cancelled)
      (invoice: c.invoice, at: c.at, sign: -1),
  ];
  // By time, a bill ahead of its own cancellation.
  entries.sort((a, b) {
    final byTime = a.at.compareTo(b.at);
    return byTime != 0 ? byTime : b.sign.compareTo(a.sign);
  });
  return _csv(billsCsvHeaders, [
    for (final e in entries)
      for (final part in _parts(e.invoice.lines))
        [
          _date(e.at),
          e.sign > 0 ? 'Bill' : 'Cancelled',
          csvText(e.invoice.number),
          BillingStrings.documentTypeLabel(e.invoice.documentType),
          csvText(accounts.patientNumbers[e.invoice.patientId] ?? ''),
          part.gstClass.description,
          csvText(part.code),
          _percent(part.rate),
          for (final amount in [
            part.gross,
            part.discount,
            part.value,
            part.tax,
            part.value + part.tax,
          ])
            csvAmount(e.sign > 0 ? amount : -amount),
        ],
  ]);
}

/// Payments and refunds, by day.
String paymentsCsv(AccountsExportBundle accounts) => _csv(paymentsCsvHeaders, [
  for (final p in accounts.payments)
    [
      _date(p.receivedAt),
      p.isRefund
          ? 'Refund'
          : p.invoiceId == null
          ? 'Payment without a bill'
          : 'Payment',
      csvText(accounts.invoiceNumbers[p.invoiceId] ?? ''),
      csvText(accounts.patientNumbers[p.patientId] ?? ''),
      BillingStrings.paymentMethodLabel(p.method),
      csvText(p.reference ?? ''),
      csvAmount(p.isRefund ? -p.amount : p.amount),
    ],
]);

/// One bill's lines that share a supply class, a code and a rate.
class _Part {
  _Part(InvoiceLine line)
    : gstClass = line.gstClass,
      code = line.sacHsnCode,
      rate = line.taxRatePercent;

  final GstClass gstClass;
  final String code;
  final num rate;
  Money gross = const Money.zero();
  Money discount = const Money.zero();
  Money value = const Money.zero();
  Money tax = const Money.zero();
}

Iterable<_Part> _parts(List<InvoiceLine> lines) {
  final parts = <(GstClass, String, num), _Part>{};
  for (final l in lines) {
    parts.putIfAbsent((
        l.gstClass,
        l.sacHsnCode,
        l.taxRatePercent,
      ), () => _Part(l))
      ..gross += l.gross
      ..discount += l.discount
      ..value += l.taxableValue
      ..tax += l.taxAmount;
  }
  return parts.values;
}

/// The byte order mark makes Excel read the file as UTF-8.
String _csv(List<String> headers, List<List<String>> rows) => [
  '\uFEFF',
  for (final row in [headers, ...rows]) '${row.map(csvEscape).join(',')}\r\n',
].join();

/// A plain number a spreadsheet can add up: `-1250.50`, no symbol or commas.
String csvAmount(Money amount) =>
    '${amount.isNegative ? '-' : ''}${amount.paise.abs() ~/ 100}'
    '.${amount.fractionPaise.toString().padLeft(2, '0')}';

/// Typed text made safe for a spreadsheet: one that starts like a formula
/// would run as one, and a number of more than 15 digits would lose its last
/// ones. An apostrophe in front keeps both as text.
String csvText(String value) {
  final text = value.trim();
  final risky =
      text.startsWith(RegExp('[=+@-]')) || RegExp(r'^\d{16,}$').hasMatch(text);
  return risky ? "'$text" : text;
}

/// Year first, which every spreadsheet reads as the same day.
String _date(DateTime at) => at.toLocal().toIso8601String().substring(0, 10);

String _percent(num rate) =>
    rate == rate.roundToDouble() ? rate.toStringAsFixed(0) : rate.toString();
