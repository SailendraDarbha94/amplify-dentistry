import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/money/money_model.dart';
import 'package:ampdent_mobile/features/money/money_strings.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _t = DateTime.utc(2026, 10, 25, 5);

Payment _payment(
  int rupees, {
  PaymentMethod method = PaymentMethod.cash,
  bool refund = false,
}) => Payment(
  id: 'p-$rupees-${method.name}-$refund',
  clinicId: 'c',
  patientId: 'a',
  amount: Money.rupees(rupees),
  method: method,
  receivedAt: _t,
  receivedBy: 'm',
  isRefund: refund,
  createdAt: _t,
);

Invoice _invoice(String id, String patientId, DateTime issuedAt) => Invoice(
  id: id,
  clinicId: 'c',
  patientId: patientId,
  number: id,
  issuedAt: issuedAt,
  issuedBy: 'm',
  documentType: InvoiceDocumentType.receipt,
  status: InvoiceStatus.issued,
  grandTotal: const Money.rupees(1000),
  createdAt: issuedAt,
  updatedAt: issuedAt,
);

void main() {
  test('takings keep refunds with the method they went out by', () {
    final t = Takings.of([
      _payment(1000),
      _payment(500),
      _payment(200, refund: true),
      _payment(300, method: PaymentMethod.card, refund: true),
      _payment(4000, method: PaymentMethod.upi),
    ]);
    expect(t.methods, [
      PaymentMethod.cash,
      PaymentMethod.upi,
      PaymentMethod.card,
    ]);
    expect(t.net(PaymentMethod.cash), const Money.rupees(1300));
    expect(t.net(PaymentMethod.card), const Money.rupees(-300));
    expect(t.total, const Money.rupees(5000));
    expect(
      t.methods.map(t.net).total,
      t.total,
      reason: 'the lines add up to the total',
    );
  });

  test('spans step over month ends and know the present', () {
    final day = MoneySpan.day(DateTime(2026, 10, 31, 23, 59));
    expect(day.from, DateTime(2026, 10, 31));
    expect(day.shift(1).from, DateTime(2026, 11));
    expect(day.contains(DateTime(2026, 10, 31, 23, 59, 59)), isTrue);
    expect(day.contains(DateTime(2026, 11)), isFalse);
    final month = MoneySpan.month(DateTime(2026, 1, 31));
    expect(month.shift(-1).from, DateTime(2025, 12));
    expect(month.shift(1).to, DateTime(2026, 3));
    expect(day, MoneySpan.day(DateTime(2026, 10, 31)));
  });

  test('dues come from the balance; bills only add their count and age', () {
    final now = _t;
    final dues = duesFrom(
      balances: {
        'small': const Money.rupees(300),
        'big': const Money.rupees(2000),
        'correction': const Money.rupees(500),
      },
      invoices: [
        _invoice('i1', 'big', now.subtract(const Duration(days: 45))),
        _invoice('i2', 'big', now.subtract(const Duration(days: 3))),
        _invoice('i3', 'small', now),
        // Covered by an advance: no balance, so not a due.
        _invoice('i4', 'covered', now),
      ],
    );
    expect(dues.map((d) => d.patientId), ['big', 'correction', 'small']);
    expect(dues.first.openInvoices, 2);
    expect(dues.first.daysOld(now), 45);
    expect(dues[1].daysOld(now), isNull);
  });

  test('the bill line reads as a sentence', () {
    expect(MoneyStrings.openBills(1, 0), '1 unpaid bill, today');
    expect(MoneyStrings.openBills(1, 1), '1 unpaid bill, 1 day old');
    expect(MoneyStrings.openBills(2, 45), '2 unpaid bills, oldest 45 days');
  });
}
