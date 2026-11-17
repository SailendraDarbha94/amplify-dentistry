import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// A clinic without a GSTIN charges no GST (CGST Act s.32(1)): every line
/// of its receipts and estimates is at 0%, decided by its registration when
/// the document is issued (README.md, "GST rates").
void main() {
  late TestEnv env;

  tearDown(() => env.close());

  Future<void> open({required bool registered}) async =>
      env = await TestEnv.open(gstRegistered: registered);

  /// Exempt RCT Rs 5,000, cosmetic whitening Rs 10,000, goods kit Rs 500.
  Invoice threeClasses({num whiteningRate = 0}) => draftInvoice(
    lines: [
      invoiceLine(),
      invoiceLine(
        id: 'il-2',
        description: 'Teeth whitening',
        unitPrice: const Money.rupees(10000),
        gstClass: GstClass.cosmeticTaxable,
        sac: '999722',
      ).copyWith(taxRatePercent: whiteningRate),
      invoiceLine(
        id: 'il-3',
        description: 'Brush kit',
        unitPrice: const Money.rupees(500),
        gstClass: GstClass.goods,
        sac: '9603',
      ),
    ],
  );

  List<num> rates(Invoice invoice) => [
    for (final l in invoice.lines) l.taxRatePercent,
  ];

  void expectNoGst(Invoice issued) {
    expect(issued.documentType, InvoiceDocumentType.receipt);
    expect(rates(issued), [0, 0, 0]);
    expect(issued.taxTotal, const Money.zero());
    expect(issued.grandTotal, const Money.rupees(15500));
    expect(issued.grandTotal, issued.taxableTotal);
  }

  group('invoices', () {
    test('an unregistered clinic issues a receipt with no GST on any '
        'line', () async {
      await open(registered: false);
      final billing = env.repos.billing;
      await billing.saveDraft(ctx, threeClasses());
      expectNoGst(await billing.issueInvoice(ctx, 'inv-1', at: t0));
      final charge = (await billing.ledger(patientId)).single;
      expect(charge.entryType, LedgerEntryType.charge);
      expect(charge.amount, const Money.rupees(15500));
    });

    test('also when issued with the rate table the new-invoice page '
        'passes', () async {
      await open(registered: false);
      expectNoGst(
        await env.repos.billing.issueDraft(
          ctx,
          threeClasses(),
          rates: GstRateTable.indiaDefaults(),
          at: t0,
        ),
      );
    });

    test('a draft saved with tax and issued after the GSTIN is cleared is '
        'a receipt with no GST', () async {
      await open(registered: true);
      final billing = env.repos.billing;
      await billing.saveDraft(ctx, threeClasses(whiteningRate: 18));
      expect(
        (await billing.getInvoice('inv-1'))!.taxTotal,
        const Money.rupees(1800),
      );
      await env.repos.clinics.updateClinic(ctx, clinic(gstin: null));
      expectNoGst(await billing.issueInvoice(ctx, 'inv-1', at: t0));
    });

    test('a draft saved while unregistered is taxed when issued after '
        'registering', () async {
      await open(registered: false);
      final billing = env.repos.billing;
      await billing.saveDraft(ctx, threeClasses());
      await env.repos.clinics.updateClinic(ctx, clinic());
      final issued = await billing.issueInvoice(ctx, 'inv-1', at: t0);
      expect(issued.documentType, InvoiceDocumentType.invoiceCumBillOfSupply);
      expect(rates(issued), [0, 18, 5]);
      expect(issued.taxTotal, const Money.rupees(1825));
    });

    test('a registered clinic still charges its rates', () async {
      await open(registered: true);
      final issued = await env.repos.billing.issueDraft(
        ctx,
        threeClasses(),
        rates: GstRateTable.indiaDefaults(),
        at: t0,
      );
      expect(rates(issued), [0, 18, 5]);
      expect(issued.grandTotal, const Money.rupees(17325));
    });
  });

  group('estimates', () {
    Future<void> savePlan() => env.repos.treatmentPlans.savePlan(ctx, plan(), [
      planLine(),
      planLine(
        id: 'line-2',
        code: 'WHITENING-OFFICE',
        unitFee: const Money.rupees(10000),
        gstClass: GstClass.cosmeticTaxable,
        sequence: 1,
      ),
      planLine(
        id: 'line-3',
        code: 'GOODS-BRUSH-KIT',
        unitFee: const Money.rupees(800),
        gstClass: GstClass.goods,
        sequence: 2,
      ),
    ]);
    List<num> lineRates(Estimate e) => [
      for (final l in e.lines) l.taxRatePercent,
    ];

    test("an unregistered clinic's estimate carries no GST, with the stored "
        'rates or the ones passed', () async {
      await open(registered: false);
      await savePlan();
      final plans = env.repos.treatmentPlans;
      final stored = await plans.estimateFromPlan(ctx, 'plan-1', at: t0);
      final passed = await plans.estimateFromPlan(
        ctx,
        'plan-1',
        rates: GstRateTable.indiaDefaults(),
        justification: 'Fees reviewed',
        at: t0,
      );
      for (final e in [stored, passed]) {
        expect(lineRates(e), [0, 0, 0]);
        expect(e.taxTotal, const Money.zero());
        // Fees 16,800 less the three Rs 500 line discounts.
        expect(e.grandTotal, const Money.rupees(15300));
      }
    });

    test('a registered clinic still charges its rates', () async {
      await open(registered: true);
      await savePlan();
      final e = await env.repos.treatmentPlans.estimateFromPlan(
        ctx,
        'plan-1',
        at: t0,
      );
      expect(lineRates(e), [0, 18, 5]);
      // 18% of 9,500 and 5% of 300.
      expect(e.taxTotal, const Money.rupees(1725));
    });
  });
}
