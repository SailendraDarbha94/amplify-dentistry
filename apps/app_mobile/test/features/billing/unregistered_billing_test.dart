import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/billing/billing_strings.dart';
import 'package:ampdent_mobile/features/billing/invoice_draft.dart';
import 'package:ampdent_mobile/features/billing/new_invoice_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'billing_fixtures.dart';
import 'billing_test_env.dart';

/// A clinic without a GSTIN charges no GST: the new-invoice page shows
/// none and issues a receipt without it, and the preview always charges
/// what the issued invoice charges.
void main() {
  const base = '/patients/$testPatientId/billing';

  List<num> rates(Invoice invoice) => [
    for (final l in invoice.lines) l.taxRatePercent,
  ];

  group('an unregistered clinic', () {
    late BillingTestEnv env;

    setUp(() async => env = await BillingTestEnv.open(gstRegistered: false));
    tearDown(() => env.close());

    testWidgets('previews and issues a receipt with no GST', (tester) async {
      await seedTwoProcedures(env);
      await env.pump(tester, '$base/invoice/new');
      // The lines keep their class but show no SAC/HSN code or GST label.
      expect(find.textContaining(BillingStrings.sacHsn), findsNothing);
      expect(find.textContaining('GST:'), findsNothing);
      expect(find.text('Cosmetic'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('invoice-grand-total')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await settle(tester, frames: 2);
      expect(find.byKey(const ValueKey('invoice-tax-total')), findsNothing);
      expect(find.text(BillingStrings.taxable), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('invoice-grand-total')),
          matching: find.text('₹14,000.00'),
        ),
        findsOneWidget,
      );
      expect(find.text('Receipt'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('invoice-issue')));
      await settle(tester, frames: 12);
      final issued = (await env.repos.billing.invoicesForPatient(testPatientId))
          .single;
      expect(issued.documentType, InvoiceDocumentType.receipt);
      expect(rates(issued), [0, 0]);
      expect(issued.taxTotal, const Money.zero());
      expect(issued.grandTotal, const Money.rupees(14000));
      // The detail page shows no GST either. Issue opens it with the PDF
      // preview on top; close the preview to read the page.
      expect(env.location, '$base/invoice/${issued.id}');
      await tester.pageBack();
      await settle(tester, frames: 10);
      expect(find.byKey(const ValueKey('invoice-status')), findsOneWidget);
      expect(find.textContaining('Tooth 46'), findsOneWidget);
      expect(find.textContaining(BillingStrings.sacHsn), findsNothing);
      await tester.scrollUntilVisible(
        find.text(BillingStrings.grandTotal),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const ValueKey('invoice-tax-total')), findsNothing);
    });
  });

  testWidgets('the totals card shows GST on a receipt an older build '
      'taxed, and none on one without tax', (tester) async {
    Invoice receipt({required num whiteningRate}) => computeInvoiceTotals(
      Invoice(
        id: 'inv',
        clinicId: testClinicId,
        patientId: testPatientId,
        number: 'INV-1',
        documentType: InvoiceDocumentType.receipt,
        issuedAt: billingNow,
        lines: [
          InvoiceLine(
            id: 'l1',
            description: 'Teeth whitening',
            unitPrice: const Money.rupees(8000),
            gstClass: GstClass.cosmeticTaxable,
            sacHsnCode: '999722',
            taxRatePercent: whiteningRate,
          ),
        ],
        issuedBy: testDentistId,
        createdAt: billingNow,
        updatedAt: billingNow,
      ),
    );
    Future<void> pumpCard(Invoice invoice) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: InvoiceTotalsCard(invoice: invoice),
          ),
        ),
      ),
    );
    await pumpCard(receipt(whiteningRate: 18));
    expect(find.byKey(const ValueKey('invoice-tax-total')), findsOneWidget);
    expect(find.text('₹1,440.00'), findsOneWidget);
    await pumpCard(receipt(whiteningRate: 0));
    expect(find.byKey(const ValueKey('invoice-tax-total')), findsNothing);
    expect(find.text(BillingStrings.taxable), findsNothing);
  });

  test('the preview charges what issue charges, registered or not', () async {
    for (final registered in [true, false]) {
      final env = await BillingTestEnv.open(gstRegistered: registered);
      try {
        final procedures = await seedTwoProcedures(env);
        final preview = buildDraftInvoice(
          id: 'preview',
          clinicId: testClinicId,
          patientId: testPatientId,
          issuedBy: testDentistId,
          lines: draftLinesFromProcedures(
            procedures,
            catalog: fixtureCatalog(),
            notation: ToothNotation.fdi,
          ),
          rates: await env.repos.clinics.loadGstRateTable(testClinicId),
          clinicGstRegistered: registered,
          now: billingNow,
        );
        final issued = await issueFixtureInvoice(env, procedures);
        expect(rates(issued), rates(preview), reason: 'registered $registered');
        expect(issued.taxTotal, preview.taxTotal);
        expect(issued.grandTotal, preview.grandTotal);
        expect(issued.documentType, preview.documentType);
        expect(issued.taxTotal.isZero, !registered);
      } finally {
        await env.close();
      }
    }
  });
}
