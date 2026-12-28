import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/share_files.dart';
import 'package:ampdent_mobile/features/money/accountant_button.dart';
import 'package:ampdent_mobile/features/money/money_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../recall/feature_harness.dart';

/// Money > Takings > Month > Send to accountant, over a real database.
void main() {
  late FeatureHarness h;
  late List<GeneratedFile> sent;
  late String? title;

  Future<void> open(WidgetTester tester) async {
    sent = [];
    title = null;
    h = await FeatureHarness.open(
      initialLocation: '/money',
      overrides: [
        accountsSharerProvider.overrideWithValue((
          files, {
          subject,
          text,
        }) async {
          sent = files;
          title = subject;
        }),
      ],
    );
    addTearDown(h.close);
  }

  Future<void> pay(int rupees, DateTime at) =>
      h.env.repos.billing.recordPayment(
        testCtx,
        Payment(
          id: newId(),
          clinicId: testClinicId,
          patientId: testPatientId,
          amount: Money.rupees(rupees),
          method: PaymentMethod.cash,
          receivedAt: at.toUtc(),
          receivedBy: testDentistId,
          createdAt: h.now.toUtc(),
        ),
      );

  Future<void> bill() => h.env.repos.billing.issueDraft(
    testCtx,
    Invoice(
      id: newId(),
      clinicId: testClinicId,
      patientId: testPatientId,
      number: '',
      issuedAt: h.now.toUtc(),
      issuedBy: testDentistId,
      documentType: InvoiceDocumentType.receipt,
      lines: [
        InvoiceLine(
          id: newId(),
          description: 'Root canal',
          unitPrice: const Money.rupees(4000),
          gstClass: GstClass.exemptHealthcare,
          sacHsnCode: '999312',
        ),
      ],
      createdAt: h.now.toUtc(),
      updatedAt: h.now.toUtc(),
    ),
    at: h.now.toUtc(),
  );

  final button = find.byKey(const ValueKey('money-accountant'));

  Future<void> tapSend(WidgetTester tester) async {
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester, frames: 12);
  }

  Future<void> showMonth(WidgetTester tester) async {
    await h.pumpApp(tester);
    await settle(tester, frames: 10);
    expect(button, findsNothing, reason: 'a day is not handed over');
    await tester.tap(find.text(MoneyStrings.month));
    await settle(tester, frames: 12);
  }

  testWidgets('sends the month on show as two files', (tester) async {
    await open(tester);
    await bill();
    await pay(1500, h.now);
    await pay(999, DateTime(h.now.year, h.now.month - 1, 12));
    await showMonth(tester);
    await tapSend(tester);

    expect(find.text('Send October 2026 to the accountant?'), findsOneWidget);
    expect(find.textContaining('This month is not over yet.'), findsOneWidget);
    expect(
      find.textContaining('1 bill has no final number yet.'),
      findsOneWidget,
    );
    expect(sent, isEmpty, reason: 'nothing leaves before the yes');

    await tester.tap(find.text(MoneyStrings.sendFiles));
    await settle(tester, frames: 12);
    expect(sent.map((f) => f.name), [
      'bills-2026-10.csv',
      'payments-2026-10.csv',
    ]);
    final bills = utf8.decode(sent.first.bytes);
    expect(bills, contains('4000.00'));
    expect(bills, isNot(contains('Root canal')));
    expect(bills, isNot(contains('Asha')));
    final payments = utf8.decode(sent.last.bytes);
    expect(payments, contains('1500.00'));
    expect(payments, isNot(contains('999.00')));
    expect(title, endsWith('bills and payments, October 2026'));
  });

  testWidgets('not offered to who gets only their own bills', (tester) async {
    await open(tester);
    final clinics = h.env.repos.clinics;
    final me = (await clinics.getMember(testDentistId))!;
    await clinics.upsertMember(
      testCtx,
      me.copyWith(role: ClinicRole.associateDentist),
    );
    await showMonth(tester);
    expect(button, findsNothing);
  });

  testWidgets('cancel sends nothing and records nothing', (tester) async {
    await open(tester);
    await pay(1500, h.now);
    await showMonth(tester);
    await tapSend(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester, frames: 12);
    expect(sent, isEmpty);
    final events = await h.env.repos.audit.inRange(
      testClinicId,
      DateTime(2020),
      DateTime(2100),
    );
    expect(events.where((e) => e.action == AuditAction.export), isEmpty);
    expect(tester.widget<OutlinedButton>(button).onPressed, isNotNull);
  });

  testWidgets('an empty month says so', (tester) async {
    await open(tester);
    await showMonth(tester);
    await tester.tap(find.byKey(const ValueKey('money-earlier')));
    await settle(tester, frames: 12);
    await tapSend(tester);
    expect(find.textContaining('not over yet'), findsNothing);
    await tester.tap(find.text(MoneyStrings.sendFiles));
    await settle(tester, frames: 12);
    expect(sent, isEmpty);
    expect(find.text('Nothing to send for September 2026'), findsOneWidget);
  });
}
