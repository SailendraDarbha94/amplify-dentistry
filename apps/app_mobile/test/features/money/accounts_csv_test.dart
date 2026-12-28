import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/features/money/accounts_csv.dart';
import 'package:flutter_test/flutter_test.dart';

InvoiceLine _line(
  String description,
  int rupees, {
  GstClass gstClass = GstClass.exemptHealthcare,
  num rate = 0,
  int discount = 0,
}) => InvoiceLine(
  id: description,
  description: description,
  unitPrice: Money.rupees(rupees),
  discount: Money.rupees(discount),
  gstClass: gstClass,
  sacHsnCode: gstClass.defaultCode,
  taxRatePercent: rate,
);

Invoice _bill(String number, List<InvoiceLine> lines) => computeInvoiceTotals(
  Invoice(
    id: number,
    clinicId: 'c',
    patientId: 'p',
    number: number,
    documentType: InvoiceDocumentType.invoiceCumBillOfSupply,
    status: InvoiceStatus.issued,
    issuedAt: DateTime(2026, 12, 4, 10),
    lines: lines,
    issuedBy: 'm',
    createdAt: DateTime(2026, 12, 4),
    updatedAt: DateTime(2026, 12, 4),
  ),
);

Payment _paid(
  int rupees, {
  String? invoiceId,
  bool refund = false,
  String? reference,
}) => Payment(
  id: '$rupees',
  clinicId: 'c',
  patientId: 'p',
  invoiceId: invoiceId,
  amount: Money.rupees(rupees),
  method: PaymentMethod.upi,
  reference: reference,
  isRefund: refund,
  receivedAt: DateTime(2026, 12, 5),
  receivedBy: 'm',
  createdAt: DateTime(2026, 12, 5),
);

AccountsExportBundle _accounts({
  List<Invoice> issued = const [],
  List<CancelledInvoice> cancelled = const [],
  List<Payment> payments = const [],
}) => AccountsExportBundle(
  issued: issued,
  cancelled: cancelled,
  payments: payments,
  patientNumbers: const {'p': 'P-0007'},
  invoiceNumbers: const {'b1': 'INV/2026-27/0012'},
);

List<String> _rows(String csv) {
  expect(csv, startsWith('\uFEFF'));
  expect(csv, endsWith('\r\n'));
  return csv.substring(1).trimRight().split('\r\n');
}

void main() {
  final mixed = _bill('INV/2026-27/0012', [
    _line('Root canal', 4000, discount: 500),
    _line('Filling', 1500),
    _line('Whitening', 10000, gstClass: GstClass.cosmeticTaxable, rate: 18),
  ]);

  test('one row per code and rate, without names or treatments', () {
    final rows = _rows(billsCsv(_accounts(issued: [mixed])));
    expect(rows.first, billsCsvHeaders.join(','));
    expect(rows.skip(1), [
      '2026-12-04,Bill,INV/2026-27/0012,Invoice-cum-bill of supply,P-0007,'
          'Exempt health-care service,999312,0,5500.00,500.00,5000.00,0.00,'
          '5000.00',
      '2026-12-04,Bill,INV/2026-27/0012,Invoice-cum-bill of supply,P-0007,'
          'Cosmetic service (taxable),999722,18,10000.00,0.00,10000.00,'
          '1800.00,11800.00',
    ]);
  });

  test('a bill and its cancellation add up to nothing', () {
    final rows = _rows(
      billsCsv(
        _accounts(
          issued: [mixed],
          cancelled: [(invoice: mixed, at: mixed.issuedAt)],
        ),
      ),
    ).skip(1).map((r) => r.split(',')).toList();
    expect(rows.map((r) => r[1]), ['Bill', 'Bill', 'Cancelled', 'Cancelled']);
    for (var column = 8; column < billsCsvHeaders.length; column++) {
      final paise = rows.map((r) => Money.tryParse(r[column])!.paise);
      expect(paise.reduce((a, b) => a + b), 0, reason: billsCsvHeaders[column]);
    }
  });

  test('payments: refunds are minus, one without a bill says so', () {
    final rows = _rows(
      paymentsCsv(
        _accounts(
          payments: [
            _paid(5000, invoiceId: 'b1', reference: '412345678901'),
            _paid(700),
            _paid(200, invoiceId: 'b1', refund: true),
          ],
        ),
      ),
    );
    expect(rows.skip(1), [
      '2026-12-05,Payment,INV/2026-27/0012,P-0007,UPI,412345678901,5000.00',
      '2026-12-05,Payment without a bill,,P-0007,UPI,,700.00',
      '2026-12-05,Refund,INV/2026-27/0012,P-0007,UPI,,-200.00',
    ]);
  });

  test('typed text cannot run as a formula or lose digits', () {
    expect(csvText('=HYPERLINK("x")'), "'=HYPERLINK(\"x\")");
    expect(csvText(' +91 98'), "'+91 98");
    expect(csvText('@me'), "'@me");
    expect(csvText('412345678901'), '412345678901');
    expect(csvText('1234567890123456'), "'1234567890123456");
    expect(csvText('HDFC123'), 'HDFC123');
  });

  test('amounts are plain numbers', () {
    expect(csvAmount(const Money.paise(12500050)), '125000.50');
    expect(csvAmount(const Money.paise(-5)), '-0.05');
    expect(csvAmount(const Money.zero()), '0.00');
  });
}
