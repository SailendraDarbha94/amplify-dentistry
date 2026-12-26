import 'dart:ui' as ui;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/billing/billing_strings.dart';
import 'package:ampdent_mobile/features/billing/qr_code_view.dart';
import 'package:ampdent_mobile/features/billing/upi_qr_block.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'billing_fixtures.dart';
import 'billing_test_env.dart';

/// Paying by UPI: the payment sheet shows a QR for the patient's own phone
/// (the clinic's phone opens no UPI app), for exactly the amount typed.
void main() {
  const base = '/patients/$testPatientId/billing';
  final qr = find.byKey(const ValueKey('pay-upi-qr'));

  String qrData(WidgetTester tester) => tester.widget<QrCodeView>(qr).data;

  group('the payment sheet, paying by UPI', () {
    late BillingTestEnv env;
    late Invoice invoice;

    setUp(() async {
      env = await BillingTestEnv.open();
      invoice = await issueFixtureInvoice(env, await seedTwoProcedures(env));
    });
    tearDown(() => env.close());

    Future<void> openSheetOnUpi(WidgetTester tester) async {
      await env.pump(tester, '$base/invoice/${invoice.id}');
      await tester.tap(find.byKey(const ValueKey('invoice-pay')));
      await settle(tester, frames: 8);
      await tester.tap(find.byKey(const ValueKey('pay-method-upi')));
      await settle(tester, frames: 8);
    }

    testWidgets('shows a QR of the balance for the patient to scan', (
      tester,
    ) async {
      await openSheetOnUpi(tester);
      expect(qr, findsOneWidget);
      expect(
        qrData(tester),
        upiPayLink(
          vpa: 'smile@upi',
          payeeName: 'Smile Dental',
          amount: const Money.rupees(15440),
          note: invoice.number,
        ),
      );
      expect(find.text(BillingStrings.scanToPay('₹15,440.00')), findsOneWidget);
      expect(find.text('smile@upi'), findsOneWidget);
      expect(find.text(BillingStrings.upiScanHint), findsOneWidget);
      // On screen in full, not under the keyboard or below the fold.
      final box = tester.getRect(qr);
      expect(box.width, 216);
      expect(box.top, greaterThanOrEqualTo(0));
      expect(box.bottom, lessThanOrEqualTo(800));
      expect(tester.testTextInput.isVisible, isFalse);
      // No button that opens a UPI app on the clinic's own phone.
      expect(find.byKey(const ValueKey('pay-upi-open')), findsNothing);
    });

    testWidgets('the QR follows the amount and never asks for too much', (
      tester,
    ) async {
      await openSheetOnUpi(tester);
      final amount = find.byKey(const ValueKey('pay-amount'));

      await tester.enterText(amount, '5000');
      await settle(tester, frames: 2);
      expect(
        Uri.parse(qrData(tester)).queryParameters['am'],
        '5000.00',
        reason: 'a part payment asks for the part',
      );
      expect(find.text(BillingStrings.scanToPay('₹5,000.00')), findsOneWidget);

      await tester.enterText(amount, '20000');
      await settle(tester, frames: 2);
      expect(qr, findsNothing);
      expect(find.text(BillingStrings.upiQrAmountTooHigh), findsOneWidget);

      await tester.enterText(amount, '');
      await settle(tester, frames: 2);
      expect(qr, findsNothing);
      expect(find.text(BillingStrings.upiQrNeedsAmount), findsOneWidget);

      await tester.enterText(amount, '15440');
      await settle(tester, frames: 2);
      expect(Uri.parse(qrData(tester)).queryParameters['am'], '15440.00');
    });

    testWidgets('the payment is recorded by hand, with its reference', (
      tester,
    ) async {
      await openSheetOnUpi(tester);
      final reference = find.byKey(const ValueKey('pay-reference'));
      await tester.ensureVisible(reference);
      await tester.enterText(reference, 'UTR4455');
      final save = find.byKey(const ValueKey('pay-save'));
      await tester.ensureVisible(save);
      await settle(tester, frames: 2);
      // Showing the QR saved nothing.
      expect(await env.repos.billing.paymentsForInvoice(invoice.id), isEmpty);
      await tester.tap(save);
      await settle(tester, frames: 12);

      final payment = (await env.repos.billing.paymentsForInvoice(invoice.id))
          .single;
      expect(payment.method, PaymentMethod.upi);
      expect(payment.amount, const Money.rupees(15440));
      expect(payment.reference, 'UTR4455');
      expect(
        (await env.repos.billing.getInvoice(invoice.id))!.status,
        InvoiceStatus.paid,
      );
    });

    testWidgets('a clinic without a UPI id is pointed to the setting', (
      tester,
    ) async {
      final clinic = testClinic();
      await env.repos.clinics.updateClinic(
        testCtx,
        Clinic(
          id: clinic.id,
          name: clinic.name,
          city: clinic.city,
          stateCode: clinic.stateCode,
          pincode: clinic.pincode,
          phone: clinic.phone,
          gstin: clinic.gstin,
          createdAt: clinic.createdAt,
          updatedAt: billingNow.toUtc(),
        ),
      );
      await openSheetOnUpi(tester);
      expect(qr, findsNothing);
      expect(find.text(BillingStrings.upiNotConfigured), findsOneWidget);
    });
  });

  group('UpiQrBlock.link', () {
    UpiQrBlock block({Money? amount, Money? max, Clinic? clinic}) => UpiQrBlock(
      clinic: clinic ?? testClinic(),
      amount: amount,
      max: max,
      note: 'INV/2026-27/0001',
    );

    test('is the UPI link for the amount, with the invoice as the note', () {
      expect(
        block(amount: const Money.paise(125050)).link,
        'upi://pay?pa=smile@upi&pn=Smile%20Dental&am=1250.50&cu=INR'
        '&tn=INV%2F2026-27%2F0001',
      );
      expect(
        block(
          amount: const Money.rupees(500),
          max: const Money.rupees(500),
        ).link,
        isNotNull,
      );
    });

    test('is null without an amount that can be saved', () {
      expect(block().link, isNull);
      expect(block(amount: const Money.zero()).link, isNull);
      expect(
        block(
          amount: const Money.rupees(501),
          max: const Money.rupees(500),
        ).link,
        isNull,
      );
    });
  });

  testWidgets('QrCodeView draws its modules black on white, quiet zone and '
      'all, whatever the theme', (tester) async {
    const data = 'upi://pay?pa=smile@upi&pn=Smile%20Dental&am=15440.00&cu=INR';
    const size = 216.0;
    final boundary = GlobalKey();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Center(
          child: RepaintBoundary(
            key: boundary,
            child: const QrCodeView(data: data, size: size),
          ),
        ),
      ),
    );

    final modules = QrCodeView.imageFor(data);
    final count = modules.moduleCount;
    final pixels = await tester.runAsync(() async {
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return (image.width, bytes!);
    });
    final (width, bytes) = pixels!;
    expect(width, size);
    bool dark(double x, double y) {
      final at = (y.floor() * width + x.floor()) * 4;
      final rgb = [for (var i = 0; i < 3; i++) bytes.getUint8(at + i)];
      expect(rgb.toSet(), anyOf({0}, {255}), reason: 'only black or white');
      return rgb.first == 0;
    }

    // Whole pixels per module, the code centred in what is left.
    final module = (size / (count + 2 * QrCodeView.quietModules))
        .floorToDouble();
    final origin = (size - count * module) / 2;
    expect(origin, greaterThanOrEqualTo(QrCodeView.quietModules * module));
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        expect(
          dark(origin + (col + 0.5) * module, origin + (row + 0.5) * module),
          modules.isDark(row, col),
          reason: 'module row $row, column $col',
        );
      }
    }
    // The quiet zone is white on every side.
    for (var i = 0.5; i < size; i += module) {
      for (final edge in [origin - module / 2, size - origin + module / 2]) {
        expect(dark(i, edge), isFalse);
        expect(dark(edge, i), isFalse);
      }
    }
  });
}
