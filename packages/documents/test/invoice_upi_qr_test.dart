import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_documents/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

import 'fixtures.dart';

/// [w] and every widget laid out under it.
Iterable<pw.Widget> widgetsUnder(pw.Widget w) sync* {
  yield w;
  final children = switch (w) {
    pw.MultiChildWidget() => w.children,
    pw.SingleChildWidget() => [?w.child],
    pw.Container() => [?w.child],
    pw.SizedBox() => [?w.child],
    _ => const <pw.Widget>[],
  };
  for (final child in children) {
    yield* widgetsUnder(child);
  }
}

/// The QR codes [builder] lays out in its body.
List<pw.BarcodeWidget> qrCodes(InvoicePdf builder) => [
  for (final w in laidOutBody(builder))
    ...widgetsUnder(w).whereType<pw.BarcodeWidget>(),
];

/// An invoice prints a UPI QR for the balance while there is one to pay,
/// to the UPI id from the clinic's settings.
void main() {
  final withUpi = clinic.copyWith(upiVpa: 'smile@okbank');

  InvoicePdf pdf({
    Clinic? of,
    Invoice? invoice,
    List<Payment> payments = const [],
    DocumentPaper paper = DocumentPaper.a4,
  }) => InvoicePdf(
    clinic: of ?? withUpi,
    patient: patient,
    invoice: invoice ?? sampleInvoice(),
    payments: payments,
    theme: testTheme(paper: paper),
  );

  test('prints a QR that pays exactly the balance due', () async {
    final builder = pdf(payments: samplePayments);
    // Rs 3,885 billed, Rs 1,500 received.
    expect(builder.balanceDue, const Money.rupees(2385));
    expect(
      builder.upiBalanceLink,
      'upi://pay?pa=smile@okbank&pn=Smile%20Dental%20Care&am=2385.00&cu=INR'
      '&tn=SDC%2F26-27%2F0042',
    );
    final qr = qrCodes(builder).single;
    expect(qr.dataString, builder.upiBalanceLink);
    expect(qr.width, InvoicePdf.upiQrSize);

    final text = bodyText(builder);
    expect(text, contains('Scan to pay ₹2,385.00'));
    expect(text, contains('UPI ID: smile@okbank'));
    // The QR asks for what the totals call the balance.
    expect(builder.totalsRows.last.key, 'Balance due');
    expect(builder.totalsRows.last.value, '₹2,385.00');

    final bytes = await builder.build();
    expect(String.fromCharCodes(bytes.sublist(0, 4)), '%PDF');
    expect(builder.pageCount, 1);
  });

  test('without the payment list the balance comes from the invoice', () {
    final builder = pdf();
    expect(builder.paid, const Money.rupees(1500));
    expect(Uri.parse(builder.upiBalanceLink!).queryParameters['am'], '2385.00');
  });

  test('a refund puts its amount back on the QR', () {
    final refund = Payment(
      id: 'pay-3',
      clinicId: clinic.id,
      patientId: patient.id,
      invoiceId: 'invoice-1',
      amount: const Money.rupees(500),
      method: PaymentMethod.cash,
      receivedAt: now,
      receivedBy: 'Reception',
      isRefund: true,
      note: 'Overcharged',
      createdAt: now,
    );
    final builder = pdf(payments: [...samplePayments, refund]);
    expect(Uri.parse(builder.upiBalanceLink!).queryParameters['am'], '2885.00');
  });

  test('takes no extra page, on A4 or on A5', () async {
    for (final paper in DocumentPaper.values) {
      final plain = pdf(of: clinic, payments: samplePayments, paper: paper);
      final withQr = pdf(payments: samplePayments, paper: paper);
      expect(qrCodes(withQr), hasLength(1));
      await plain.build();
      await withQr.build();
      expect(withQr.pageCount, plain.pageCount, reason: paper.name);
    }
  });

  group('prints no QR', () {
    void expectNone(InvoicePdf builder) {
      expect(builder.upiBalanceLink, isNull);
      expect(qrCodes(builder), isEmpty);
      expect(bodyText(builder).where((t) => t.contains('UPI ID')), isEmpty);
    }

    test('when the clinic has no UPI id', () {
      expectNone(pdf(of: clinic, payments: samplePayments));
      expectNone(pdf(of: clinic.copyWith(upiVpa: '  ')));
    });

    test('when nothing is owed', () {
      final invoice = sampleInvoice();
      expectNone(
        pdf(
          invoice: invoice.copyWith(
            status: InvoiceStatus.paid,
            amountPaid: invoice.grandTotal,
          ),
        ),
      );
      // Paid in full according to the payments, whatever the row says.
      expectNone(
        pdf(
          invoice: invoice,
          payments: [
            samplePayments.first,
            Payment(
              id: 'pay-4',
              clinicId: clinic.id,
              patientId: patient.id,
              invoiceId: 'invoice-1',
              amount: invoice.grandTotal - samplePayments.first.amount,
              method: PaymentMethod.cash,
              receivedAt: now,
              receivedBy: 'Reception',
              createdAt: now,
            ),
          ],
        ),
      );
    });

    test('on a voided invoice or one that was never issued', () {
      expectNone(
        pdf(
          invoice: sampleInvoice().copyWith(
            status: InvoiceStatus.voided,
            voidReason: 'Duplicate entry',
          ),
        ),
      );
      final draft = sampleReceipt();
      expect(draft.status, InvoiceStatus.draft);
      expectNone(pdf(invoice: draft));
    });
  });
}
