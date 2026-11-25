import 'package:ampdent_core/ampdent_core.dart';
import 'package:test/test.dart';

/// What a clinic charges and prints for GST (gst_charge.dart): nothing at
/// all without a GSTIN (CGST Act s.32(1)), its table rate when registered.
void main() {
  final at = DateTime.utc(2026, 10, 18, 9);
  // Before the default goods row (22 Sep 2025): no goods rate is in force.
  final beforeGoods = DateTime.utc(2025, 1, 1);
  final table = GstRateTable.indiaDefaults();

  group('gstPercentCharged', () {
    test('an unregistered clinic is charged nothing in any class, with or '
        'without a rate in force', () {
      for (final c in GstClass.values) {
        expect(
          gstPercentCharged(table, c, clinicGstRegistered: false, at: at),
          0,
          reason: '$c',
        );
        expect(
          gstPercentCharged(
            GstRateTable(const []),
            c,
            clinicGstRegistered: false,
            at: at,
          ),
          0,
        );
      }
      expect(
        gstPercentCharged(
          table,
          GstClass.goods,
          clinicGstRegistered: false,
          at: beforeGoods,
        ),
        0,
      );
    });

    test('a registered clinic is charged the table rate, and nothing is '
        'charged at a guessed rate', () {
      num charged(GstClass c, {DateTime? on}) =>
          gstPercentCharged(table, c, clinicGstRegistered: true, at: on ?? at);
      expect(charged(GstClass.exemptHealthcare), 0);
      expect(charged(GstClass.cosmeticTaxable), 18);
      expect(charged(GstClass.goods), 5);
      expect(charged(GstClass.standardTaxable), 18);
      expect(
        () => charged(GstClass.goods, on: beforeGoods),
        throwsA(isA<StateError>()),
      );
    });

    test('the display form gives 0 unregistered and null for a registered '
        'class with no rate in force', () {
      num? shown(GstClass c, {required bool registered, DateTime? on}) =>
          gstPercentChargedOrNull(
            table,
            c,
            clinicGstRegistered: registered,
            at: on ?? at,
          );
      expect(shown(GstClass.cosmeticTaxable, registered: false), 0);
      expect(shown(GstClass.goods, registered: false, on: beforeGoods), 0);
      expect(shown(GstClass.cosmeticTaxable, registered: true), 18);
      expect(shown(GstClass.goods, registered: true, on: beforeGoods), isNull);
    });
  });

  group('invoiceShowsGst', () {
    InvoiceLine line(GstClass c, num rate, {Money? discount}) => InvoiceLine(
      id: 'l-${c.name}-$rate',
      description: c.name,
      unitPrice: const Money.rupees(1000),
      discount: discount ?? const Money.zero(),
      gstClass: c,
      sacHsnCode: c.defaultCode,
      taxRatePercent: rate,
    );
    Invoice invoice(InvoiceDocumentType type, List<InvoiceLine> lines) =>
        computeInvoiceTotals(
          Invoice(
            id: 'inv',
            clinicId: 'c',
            patientId: 'p',
            number: 'INV-1',
            documentType: type,
            issuedAt: at,
            lines: lines,
            issuedBy: 'm',
            createdAt: at,
            updatedAt: at,
          ),
        );

    test('a receipt that charged no tax shows no GST', () {
      expect(
        invoiceShowsGst(
          invoice(InvoiceDocumentType.receipt, [
            line(GstClass.exemptHealthcare, 0),
            line(GstClass.cosmeticTaxable, 0),
          ]),
        ),
        isFalse,
      );
    });

    test('a receipt an older build issued with tax still shows it, even '
        'on a fully discounted line', () {
      expect(
        invoiceShowsGst(
          invoice(InvoiceDocumentType.receipt, [
            line(GstClass.cosmeticTaxable, 18),
          ]),
        ),
        isTrue,
      );
      final discounted = invoice(InvoiceDocumentType.receipt, [
        line(GstClass.cosmeticTaxable, 18, discount: const Money.rupees(1000)),
      ]);
      expect(discounted.taxTotal, const Money.zero());
      expect(invoiceShowsGst(discounted), isTrue);
    });

    test('every GST document shows GST, also with no tax at all', () {
      expect(
        invoiceShowsGst(
          invoice(InvoiceDocumentType.billOfSupply, [
            line(GstClass.exemptHealthcare, 0),
          ]),
        ),
        isTrue,
      );
      for (final type in [
        InvoiceDocumentType.taxInvoice,
        InvoiceDocumentType.invoiceCumBillOfSupply,
      ]) {
        expect(
          invoiceShowsGst(invoice(type, [line(GstClass.cosmeticTaxable, 0)])),
          isTrue,
        );
      }
    });
  });

  group('estimateShowsGst', () {
    Estimate estimate(List<(GstClass, num)> lines) => Estimate(
      id: 'est',
      clinicId: 'c',
      patientId: 'p',
      planId: 'plan',
      version: 1,
      number: 'EST-1',
      lines: [
        for (final (c, rate) in lines)
          EstimateLine(
            description: c.name,
            unitFee: const Money.rupees(1000),
            gstClass: c,
            taxRatePercent: rate,
            lineTotal: const Money.rupees(1000),
          ),
      ],
      subtotal: const Money.rupees(1000),
      discountTotal: const Money.zero(),
      taxTotal: const Money.zero(),
      grandTotal: const Money.rupees(1000),
      issuedAt: at,
      issuedBy: 'm',
      createdAt: at,
    );

    test('only an estimate with a line at a rate shows GST', () {
      expect(
        estimateShowsGst(
          estimate([
            (GstClass.exemptHealthcare, 0),
            (GstClass.cosmeticTaxable, 0),
          ]),
        ),
        isFalse,
      );
      expect(
        estimateShowsGst(estimate([(GstClass.exemptHealthcare, 0)])),
        isFalse,
      );
      expect(
        estimateShowsGst(
          estimate([
            (GstClass.exemptHealthcare, 0),
            (GstClass.cosmeticTaxable, 18),
          ]),
        ),
        isTrue,
      );
    });
  });

  group('gstRiseSinceEstimate', () {
    /// One line of Rs 10,000 less [discount] in [c] at [rate].
    Estimate quoted(
      GstClass c,
      num rate, {
      Money discount = const Money.zero(),
    }) => Estimate(
      id: 'est',
      clinicId: 'c',
      patientId: 'p',
      number: 'EST-1',
      lines: [
        EstimateLine(
          description: c.name,
          unitFee: const Money.rupees(10000),
          discount: discount,
          gstClass: c,
          taxRatePercent: rate,
          lineTotal: (const Money.rupees(10000) - discount).percent(100 + rate),
        ),
      ],
      subtotal: const Money.rupees(10000),
      discountTotal: discount,
      taxTotal: const Money.zero(),
      grandTotal: const Money.rupees(10000),
      issuedAt: at,
      issuedBy: 'm',
      createdAt: at,
    );
    Money rise(Estimate e, {required bool registered, GstRateTable? rates}) =>
        gstRiseSinceEstimate(
          e,
          rates ?? table,
          clinicGstRegistered: registered,
          at: at,
        );

    test('a taxable line quoted before the clinic registered rises by the '
        'rate it now charges', () {
      final e = quoted(GstClass.cosmeticTaxable, 0);
      expect(rise(e, registered: false), const Money.zero());
      expect(rise(e, registered: true), const Money.rupees(1800));
      expect(
        rise(
          quoted(
            GstClass.cosmeticTaxable,
            0,
            discount: const Money.rupees(2000),
          ),
          registered: true,
        ),
        const Money.rupees(1440),
      );
    });

    test('no rise: registered all along, exempt, fully discounted, a lower '
        'rate, or a class with no rate in force', () {
      expect(
        rise(quoted(GstClass.cosmeticTaxable, 18), registered: true),
        const Money.zero(),
      );
      expect(
        rise(quoted(GstClass.exemptHealthcare, 0), registered: true),
        const Money.zero(),
      );
      expect(
        rise(
          quoted(
            GstClass.cosmeticTaxable,
            0,
            discount: const Money.rupees(10000),
          ),
          registered: true,
        ),
        const Money.zero(),
      );
      final lowered = table.withRate(
        GstRate(
          gstClass: GstClass.cosmeticTaxable,
          ratePercent: 5,
          inputTaxCreditAllowed: false,
          effectiveFrom: DateTime.utc(2026, 1, 1),
        ),
      );
      expect(
        rise(
          quoted(GstClass.cosmeticTaxable, 18),
          registered: true,
          rates: lowered,
        ),
        const Money.zero(),
      );
      // A clinic whose GSTIN was cleared charges nothing: no rise either.
      expect(
        rise(quoted(GstClass.cosmeticTaxable, 18), registered: false),
        const Money.zero(),
      );
      expect(
        rise(
          quoted(GstClass.cosmeticTaxable, 0),
          registered: true,
          rates: GstRateTable(const []),
        ),
        const Money.zero(),
      );
    });

    test('a raised rate rises by the difference', () {
      expect(
        rise(quoted(GstClass.cosmeticTaxable, 5), registered: true),
        const Money.rupees(1300),
      );
    });
  });

  test('the document type still follows registration', () {
    expect(
      suggestDocumentType(
        clinicGstRegistered: false,
        lineClasses: const [GstClass.cosmeticTaxable],
      ),
      InvoiceDocumentType.receipt,
    );
    expect(
      suggestDocumentType(
        clinicGstRegistered: true,
        lineClasses: const [
          GstClass.exemptHealthcare,
          GstClass.cosmeticTaxable,
        ],
      ),
      InvoiceDocumentType.invoiceCumBillOfSupply,
    );
  });
}
