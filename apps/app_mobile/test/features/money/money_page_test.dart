import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/money/money_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../recall/feature_harness.dart';

/// The Money page over a real database: takings by day and month, dues from
/// the ledger, both live.
void main() {
  late FeatureHarness h;

  Future<void> open(WidgetTester tester) async {
    h = await FeatureHarness.open(initialLocation: '/money');
    addTearDown(h.close);
  }

  Future<void> pay(
    int rupees, {
    PaymentMethod method = PaymentMethod.cash,
    bool refund = false,
    DateTime? at,
    String patientId = testPatientId,
  }) => h.env.repos.billing.recordPayment(
    testCtx,
    Payment(
      id: newId(),
      clinicId: testClinicId,
      patientId: patientId,
      amount: Money.rupees(rupees),
      method: method,
      receivedAt: (at ?? h.now).toUtc(),
      receivedBy: testDentistId,
      isRefund: refund,
      createdAt: h.now.toUtc(),
    ),
  );

  /// Issues an invoice of [rupees] to [patientId], [daysAgo] days ago.
  Future<void> bill(
    int rupees, {
    int daysAgo = 0,
    String patientId = testPatientId,
  }) async {
    final at = h.now.subtract(Duration(days: daysAgo)).toUtc();
    await h.env.repos.billing.issueDraft(
      testCtx,
      Invoice(
        id: newId(),
        clinicId: testClinicId,
        patientId: patientId,
        number: '',
        issuedAt: at,
        issuedBy: testDentistId,
        documentType: InvoiceDocumentType.receipt,
        status: InvoiceStatus.draft,
        lines: [
          InvoiceLine(
            id: newId(),
            description: 'Consultation',
            unitPrice: Money.rupees(rupees),
            gstClass: GstClass.exemptHealthcare,
            sacHsnCode: '999312',
          ),
        ],
        createdAt: at,
        updatedAt: at,
      ),
      at: at,
    );
  }

  String amount(String key) =>
      (find.byKey(ValueKey(key)).evaluate().single.widget as MoneyText).amount;

  Finder inside(String key, String text) =>
      find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(text));

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await settle(tester, frames: 12);
  }

  testWidgets("today's takings by method, refunds taken off", (tester) async {
    await open(tester);
    await pay(1000);
    await pay(200, refund: true);
    await pay(1500, method: PaymentMethod.upi);
    await pay(9999, at: h.now.subtract(const Duration(days: 1)));
    await h.pumpApp(tester);
    await settle(tester, frames: 10);

    expect(amount('money-total'), '₹2,300.00');
    expect(inside('money-method-cash', '₹800.00'), findsOneWidget);
    expect(inside('money-method-cash', '₹200.00 refunded'), findsOneWidget);
    expect(inside('money-method-upi', '₹1,500.00'), findsOneWidget);
    expect(find.text('${MoneyStrings.payments} (3)'), findsOneWidget);
    expect(find.text('Asha Rao'), findsNWidgets(3));

    // Yesterday, and nothing later than today.
    IconButton later() =>
        tester.widget(find.byKey(const ValueKey('money-later')));
    expect(later().onPressed, isNull);
    await tap(tester, 'money-earlier');
    expect(amount('money-total'), '₹9,999.00');
    expect(later().onPressed, isNotNull);
    await tap(tester, 'money-earlier');
    expect(find.text(MoneyStrings.noPayments), findsOneWidget);

    // The month holds all of it.
    await tester.tap(find.text(MoneyStrings.month));
    await settle(tester, frames: 12);
    expect(amount('money-total'), '₹12,299.00');
  });

  testWidgets('a payment recorded while the page is open is counted', (
    tester,
  ) async {
    await open(tester);
    await h.pumpApp(tester);
    await settle(tester, frames: 10);
    expect(find.text(MoneyStrings.noPayments), findsOneWidget);
    await pay(700);
    await settle(tester, frames: 12);
    expect(amount('money-total'), '₹700.00');
  });

  testWidgets('dues: largest first, advances taken off, gone once paid', (
    tester,
  ) async {
    await open(tester);
    await h.env.addPatient(testPatient(id: 'patient-2', firstName: 'Vikram'));
    await h.env.addPatient(testPatient(id: 'patient-3', firstName: 'Meena'));
    await bill(1000, daysAgo: 45);
    await bill(5000, daysAgo: 3, patientId: 'patient-2');
    await bill(400, patientId: 'patient-3');
    await pay(400, patientId: 'patient-3');
    await h.pumpApp(tester);
    await tap(tester, 'money-tab-dues');

    expect(amount('money-total-owed'), '₹6,000.00');
    expect(find.text('2 patients'), findsOneWidget);
    expect(find.byKey(const ValueKey('money-due-patient-3')), findsNothing);
    expect(
      tester.getTopLeft(find.text('Vikram Rao')).dy,
      lessThan(tester.getTopLeft(find.text('Asha Rao')).dy),
    );
    expect(find.text('1 unpaid bill, 45 days old'), findsOneWidget);

    await pay(1000);
    await settle(tester, frames: 12);
    expect(
      find.byKey(const ValueKey('money-due-$testPatientId')),
      findsNothing,
    );
    expect(amount('money-total-owed'), '₹5,000.00');

    await tap(tester, 'money-call-patient-2');
    expect(h.launched.single.toString(), 'tel:+919876543210');
    await tap(tester, 'money-due-patient-2');
    expect(h.location, '/patients/patient-2/billing');
  });

  testWidgets('nobody owes: the list says so', (tester) async {
    await open(tester);
    await h.pumpApp(tester);
    await tap(tester, 'money-tab-dues');
    expect(find.text(MoneyStrings.noDues), findsOneWidget);
  });

  testWidgets('More opens it', (tester) async {
    await open(tester);
    await h.pumpApp(tester);
    await h.go(tester, '/more');
    await tap(tester, 'more-/money');
    expect(h.location, '/money');
  });
}
