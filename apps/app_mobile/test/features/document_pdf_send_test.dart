import 'dart:convert';
import 'dart:typed_data';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/patient_links.dart';
import 'package:ampdent_mobile/features/plan/plan_estimate_flow.dart';
import 'package:ampdent_mobile/features/prescriptions/prescription_issuer.dart';
import 'package:ampdent_mobile/features/prescriptions/rx_model.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'billing/billing_fixtures.dart';
import 'billing/billing_test_env.dart' as billing;
import 'recall/feature_harness.dart';

typedef _Shared = ({String fileName, Uint8List bytes});

/// While no patient pages are hosted, every document goes to the patient as
/// its PDF and no message with a link that opens nothing is offered.
void main() {
  late List<_Shared> shared;
  Object? shareError;

  setUp(() {
    shared = [];
    shareError = null;
  });

  Override recordShares() => pdfSharerProvider.overrideWithValue((
    bytes, {
    required fileName,
    subject,
  }) async {
    final error = shareError;
    if (error != null) throw error;
    shared.add((fileName: fileName, bytes: bytes));
  });

  /// Rendering a PDF needs real time (font assets, compression).
  Future<void> tapAndRender(WidgetTester tester, Finder button) async {
    await tester.runAsync(() async {
      await tester.tap(button);
      for (var i = 0; i < 100 && shared.isEmpty && shareError == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
      if (shareError != null) {
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    });
    await tester.pump();
  }

  void expectOnePdf(String fileName) {
    expect(shared.single.fileName, fileName);
    expect(latin1.decode(shared.single.bytes.sublist(0, 4)), '%PDF');
  }

  test('links are off until patient pages are hosted', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(patientLinksLiveProvider), isFalse);
  });

  group('invoice', () {
    late billing.BillingTestEnv env;
    late Invoice invoice;
    final button = find.byKey(const ValueKey('invoice-share-pdf'));

    Future<void> open(WidgetTester tester) async {
      env = await billing.BillingTestEnv.open(overrides: [recordShares()]);
      addTearDown(env.close);
      invoice = await issueFixtureInvoice(env, await seedTwoProcedures(env));
      await env.pump(
        tester,
        '/patients/$testPatientId/billing/invoice/${invoice.id}',
      );
      await settle(tester, frames: 10);
      await tester.scrollUntilVisible(
        button,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await settle(tester, frames: 2);
    }

    testWidgets('sends the PDF, not a link', (tester) async {
      await open(tester);
      expect(find.byKey(const ValueKey('invoice-send')), findsNothing);
      await tapAndRender(tester, button);
      expectOnePdf('${invoice.number}.pdf');
      expect(env.launched, isEmpty);
      expect(await env.repos.messages.forPatient(testPatientId), isEmpty);
    });

    testWidgets('a failed share says so and can be tried again', (
      tester,
    ) async {
      await open(tester);
      shareError = StateError('no share target');
      await tapAndRender(tester, button);
      expect(find.text(AppStrings.en.somethingWentWrong), findsOneWidget);
      shareError = null;
      await tapAndRender(tester, button);
      expectOnePdf('${invoice.number}.pdf');
    });
  });

  testWidgets('prescription: sends the PDF, not a link', (tester) async {
    final h = await FeatureHarness.open(
      initialLocation: '/patients/$testPatientId',
      overrides: [recordShares()],
    );
    addTearDown(h.close);
    await h.env.repos.prescriptions.seedDrugMasterIfEmpty();
    final amox = (await h.env.repos.prescriptions.getDrug(
      seedId('drug', 'AMOX-500'),
    ))!;
    final rx =
        await PrescriptionIssuer(
          prescriptions: h.env.repos.prescriptions,
          audit: h.env.repos.audit,
          ctx: testCtx,
          codeGenerator: () => 'ABC234',
        ).issue(
          draft: RxDraft(lines: [RxLineDraft.fromDrug(amox)]),
          patientId: testPatientId,
          prescriber: testDentist(),
          now: h.now.toUtc(),
        );
    await h.pumpApp(tester);
    await h.go(tester, '/patients/$testPatientId/prescriptions/${rx.id}');
    await settle(tester, frames: 10);
    expect(find.byKey(const ValueKey('rx-whatsapp')), findsNothing);
    final button = find.byKey(const ValueKey('rx-share'));
    await tester.ensureVisible(button);
    await tester.pump();
    await tapAndRender(tester, button);
    expectOnePdf('prescription-ABC234.pdf');
    expect(h.launched, isEmpty);
    expect(await h.env.repos.messages.forPatient(testPatientId), isEmpty);
  });

  testWidgets('estimate: the bar under the preview sends the PDF', (
    tester,
  ) async {
    final t = DateTime.utc(2026, 10, 25);
    final bytes = Uint8List.fromList(latin1.encode('%PDF-estimate'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [recordShares()],
        child: AppStringsScope(
          strings: AppStrings.en,
          child: MaterialApp(
            home: Scaffold(
              bottomNavigationBar: EstimateSendBar(
                patient: billing.testPatient(),
                clinic: billing.testClinic(),
                estimate: Estimate(
                  id: 'estimate-1',
                  clinicId: testClinicId,
                  patientId: testPatientId,
                  planId: 'plan-1',
                  number: 'EST-00001',
                  version: 1,
                  subtotal: const Money.zero(),
                  discountTotal: const Money.zero(),
                  taxTotal: const Money.zero(),
                  grandTotal: const Money.zero(),
                  issuedAt: t,
                  issuedBy: testDentistId,
                  createdAt: t,
                ),
                fileName: 'Estimate_EST-00001_v1.pdf',
                render: (_) async => bytes,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('estimate-whatsapp')), findsNothing);
    await tapAndRender(
      tester,
      find.byKey(const ValueKey('estimate-share-pdf')),
    );
    expect(shared.single.fileName, 'Estimate_EST-00001_v1.pdf');
    expect(shared.single.bytes, bytes);
  });
}
