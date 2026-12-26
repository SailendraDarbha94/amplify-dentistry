import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter/foundation.dart';

/// Money taken over some days, split by payment method.
@immutable
class Takings {
  const Takings._(this.received, this.refunded);

  /// Adds up [payments]: refunds are kept apart from what was received.
  factory Takings.of(Iterable<Payment> payments) {
    final received = <PaymentMethod, Money>{};
    final refunded = <PaymentMethod, Money>{};
    for (final p in payments) {
      final side = p.isRefund ? refunded : received;
      side[p.method] = (side[p.method] ?? const Money.zero()) + p.amount;
    }
    return Takings._(received, refunded);
  }

  /// Payments received, by method.
  final Map<PaymentMethod, Money> received;

  /// Refunds given, by method.
  final Map<PaymentMethod, Money> refunded;

  /// The methods that moved any money, in the order of [PaymentMethod].
  List<PaymentMethod> get methods => [
    for (final m in PaymentMethod.values)
      if (received.containsKey(m) || refunded.containsKey(m)) m,
  ];

  /// Received minus refunded for [method]: what the cash box or the bank
  /// should have gone up by.
  Money net(PaymentMethod method) => receivedBy(method) - refundedBy(method);

  /// Received by [method].
  Money receivedBy(PaymentMethod method) =>
      received[method] ?? const Money.zero();

  /// Refunded by [method].
  Money refundedBy(PaymentMethod method) =>
      refunded[method] ?? const Money.zero();

  /// Every payment received minus every refund.
  Money get total => received.values.total - refunded.values.total;
}

/// The local days a takings view covers: one day or one calendar month.
@immutable
class MoneySpan {
  /// The day of [date].
  MoneySpan.day(DateTime date)
    : from = DateTime(date.year, date.month, date.day),
      to = DateTime(date.year, date.month, date.day + 1),
      isMonth = false;

  /// The month of [date].
  MoneySpan.month(DateTime date)
    : from = DateTime(date.year, date.month),
      to = DateTime(date.year, date.month + 1),
      isMonth = true;

  /// First local midnight inside the span.
  final DateTime from;

  /// First local midnight after it.
  final DateTime to;

  /// Whether this is a month.
  final bool isMonth;

  /// Whether [now] falls inside, so there is no later span to go to yet.
  bool contains(DateTime now) => !now.isBefore(from) && now.isBefore(to);

  /// The span [steps] days or months later (earlier when negative).
  MoneySpan shift(int steps) => isMonth
      ? MoneySpan.month(DateTime(from.year, from.month + steps))
      : MoneySpan.day(DateTime(from.year, from.month, from.day + steps));

  @override
  bool operator ==(Object other) =>
      other is MoneySpan && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// What one patient owes the clinic.
@immutable
class PatientDue {
  /// Creates the row.
  const PatientDue({
    required this.patientId,
    required this.amount,
    this.openInvoices = 0,
    this.oldestIssuedAt,
  });

  /// The patient.
  final String patientId;

  /// Ledger balance, advances already taken off.
  final Money amount;

  /// Issued invoices with a balance left.
  final int openInvoices;

  /// Issue time of the oldest of them; null when there is none.
  final DateTime? oldestIssuedAt;

  /// Whole days since [oldestIssuedAt].
  int? daysOld(DateTime now) {
    final at = oldestIssuedAt;
    return at == null ? null : now.difference(at).inDays;
  }
}

/// Joins ledger [balances] (patient id to amount owed) with the open
/// [invoices], the largest amount first. The balance decides who is listed
/// and how much: an unpaid invoice covered by an advance is not a due.
List<PatientDue> duesFrom({
  required Map<String, Money> balances,
  required Iterable<Invoice> invoices,
}) {
  final open = <String, List<Invoice>>{};
  for (final i in invoices) {
    if (i.balance > const Money.zero()) (open[i.patientId] ??= []).add(i);
  }
  return [
    for (final MapEntry(key: id, value: amount) in balances.entries)
      PatientDue(
        patientId: id,
        amount: amount,
        openInvoices: open[id]?.length ?? 0,
        oldestIssuedAt: open[id]
            ?.map((i) => i.issuedAt)
            .reduce((a, b) => a.isBefore(b) ? a : b),
      ),
  ]..sort((a, b) {
    final byAmount = b.amount.compareTo(a.amount);
    return byAmount != 0 ? byAmount : a.patientId.compareTo(b.patientId);
  });
}
