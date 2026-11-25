import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'fixtures.dart';
import 'fixtures_clinical.dart';

/// Strings under [widget], read from the widgets a builder lays out (the
/// saved PDF compresses its text, so the bytes are not searchable).
List<String> _texts(pw.Widget widget) {
  final out = <String>[];
  void span(pw.InlineSpan s) {
    if (s is pw.TextSpan) {
      if (s.text != null) out.add(s.text!);
      s.children?.forEach(span);
    }
  }

  void walk(pw.Widget? w) {
    if (w == null) return;
    if (w is pw.RichText) {
      span(w.text);
    } else if (w is pw.Table) {
      for (final row in w.children) {
        row.children.forEach(walk);
      }
    } else if (w is pw.MultiChildWidget) {
      w.children.forEach(walk);
    } else if (w is pw.SingleChildWidget) {
      walk(w.child);
    } else if (w is pw.Container) {
      walk(w.child);
    } else if (w is pw.SizedBox) {
      walk(w.child);
    }
  }

  walk(widget);
  return out;
}

List<pw.Widget> _body(DocumentBuilder builder) =>
    builder.buildBody(pw.Context(document: PdfDocument()));

/// Every string a builder lays out in its body.
List<String> bodyText(DocumentBuilder builder) => [
  for (final w in _body(builder)) ..._texts(w),
];

/// Every string of the letterhead the builder's pages lay out.
List<String> headerText(DocumentBuilder builder) {
  final page = builder.buildPages().single as pw.MultiPage;
  final doc = PdfDocument();
  return _texts(page.header!(pw.Context(document: doc, page: PdfPage(doc))));
}

/// Alignment of each cell of the first data row of the body's first table.
List<pw.AlignmentGeometry?> firstRowAlignments(DocumentBuilder builder) {
  final table = _body(builder).whereType<pw.Table>().first;
  return [
    for (final cell in table.children[1].children)
      (cell as pw.Container).alignment,
  ];
}

void expectPdf(List<int> bytes) {
  expect(bytes.length, greaterThan(1000));
  expect(String.fromCharCodes(bytes.sublist(0, 4)), '%PDF');
}

/// No printed string contains any of [words].
Matcher mentionsNone(List<String> words) => everyElement(
  predicate<String>(
    (text) => !words.any(text.contains),
    'mentions none of $words',
  ),
);

/// [sampleInvoice] as a receipt whose lines charged no tax: exempt RCT
/// Rs 1,000, cosmetic whitening Rs 2,000 less a Rs 200 discount and goods
/// Rs 500, all at 0%.
Invoice taxFreeReceipt() {
  final taxed = sampleInvoice(type: InvoiceDocumentType.receipt);
  return computeInvoiceTotals(
    taxed.copyWith(
      lines: [
        for (final l in taxed.lines)
          l.copyWith(
            taxRatePercent: 0,
            discount: l.gstClass == GstClass.cosmeticTaxable
                ? const Money.rupees(200)
                : null,
          ),
      ],
    ),
  );
}

/// An estimate with [sampleEstimate]'s exempt lines, a cosmetic whitening
/// at [rate] and, with [goodsAtZero], a goods line at 0%.
Estimate whiteningEstimate({required num rate, bool goodsAtZero = false}) {
  final base = sampleEstimate();
  final lines = [
    ...base.lines,
    EstimateLine(
      description: 'Teeth whitening',
      unitFee: const Money.rupees(10000),
      gstClass: GstClass.cosmeticTaxable,
      taxRatePercent: rate,
      lineTotal: const Money.rupees(10000).percent(100 + rate),
    ),
    if (goodsAtZero)
      const EstimateLine(
        description: 'Brush kit',
        unitFee: Money.rupees(500),
        gstClass: GstClass.goods,
        lineTotal: Money.rupees(500),
      ),
  ];
  return Estimate(
    id: base.id,
    clinicId: base.clinicId,
    patientId: base.patientId,
    planId: base.planId,
    number: base.number,
    lines: lines,
    subtotal: lines.map((l) => l.unitFee).total,
    discountTotal: const Money.zero(),
    taxTotal: const Money.rupees(10000).percent(rate),
    grandTotal: lines.map((l) => l.lineTotal).total,
    issuedAt: base.issuedAt,
    issuedBy: base.issuedBy,
    status: base.status,
    createdAt: base.createdAt,
  );
}

/// A planned whitening line in the restoration phase.
final TreatmentPlanLine plannedWhitening = planLine(
  id: 'pl4',
  code: 'WHITENING-OFFICE',
  name: 'In-office teeth whitening',
  layman: 'Teeth whitening',
  fee: const Money.rupees(10000),
  phase: 1,
  sequence: 1,
  gstClass: GstClass.cosmeticTaxable,
);

/// A cosmetic alternative to the crown.
final TreatmentPlanLine veneerAlternative = planLine(
  id: 'pl5',
  code: 'SMILE-VNR',
  name: 'Porcelain veneer',
  layman: 'Veneer',
  fee: const Money.rupees(15000),
  tooth: t('11'),
  phase: 1,
  alternative: true,
  group: 'Instead of the crown',
  gstClass: GstClass.cosmeticTaxable,
);

void main() {
  group('InvoicePdf', () {
    test('a receipt that charged no tax prints nothing about GST, even for '
        'a clinic registered since', () async {
      final receipt = taxFreeReceipt();
      final builder = InvoicePdf(
        clinic: clinic,
        patient: patient,
        invoice: receipt,
        theme: testTheme(),
      );
      expect(builder.title, 'RECEIPT');
      expect(builder.showsGst, isFalse);
      expect(builder.supplierGstin, isNull);
      expect(headerText(builder), mentionsNone(['GSTIN']));
      expect(
        [for (final c in builder.lineColumns) c.header],
        ['#', 'Description', 'Tooth', 'Qty', 'Rate', 'Disc.', 'Amount'],
      );
      // The amount is the line total, after the whitening discount.
      final amount = builder.lineColumns.last;
      expect(
        [for (final r in receipt.lines.indexed) amount.cell(r)],
        ['1,000.00', '1,800.00', '500.00'],
      );
      expect(
        [for (final e in builder.totalsRows) e.key],
        ['Subtotal', 'Discount', 'Grand total', 'Paid', 'Balance due'],
      );
      final text = bodyText(builder);
      expect(
        text,
        mentionsNone([
          'GST',
          'Taxable',
          'SAC',
          'Exempt',
          'Place of supply',
          '999722',
          '999312',
          '9021',
        ]),
      );
      expect(text, contains('In-office teeth whitening'));
      expect(text, contains('₹3,300.00'));
      expectPdf(await builder.build());
    });

    test('a receipt an older build issued with tax still prints that tax, '
        'and no GSTIN', () {
      final builder = InvoicePdf(
        clinic: clinic,
        patient: patient,
        invoice: sampleInvoice(type: InvoiceDocumentType.receipt),
        theme: testTheme(),
      );
      expect(builder.showsGst, isTrue);
      expect(builder.supplierGstin, isNull);
      expect(headerText(builder), mentionsNone(['GSTIN']));
      final text = bodyText(builder);
      expect(text, contains('GST summary'));
      expect(text, contains('CGST'));
      expect([for (final c in builder.lineColumns) c.header], contains('GST'));
    });

    test('a GST document keeps its full line table, GST summary, place of '
        "supply and the clinic's GSTIN", () {
      for (final type in [
        InvoiceDocumentType.billOfSupply,
        InvoiceDocumentType.taxInvoice,
        InvoiceDocumentType.invoiceCumBillOfSupply,
      ]) {
        final builder = InvoicePdf(
          clinic: clinic,
          patient: patient,
          invoice: sampleInvoice(type: type),
          theme: testTheme(),
        );
        expect(builder.showsGst, isTrue);
        expect(builder.supplierGstin, clinic.gstin);
        expect(headerText(builder), contains('GSTIN: ${clinic.gstin}'));
        expect(
          [for (final c in builder.lineColumns) c.header],
          [
            '#',
            'Description',
            'Tooth',
            'Qty',
            'Rate',
            'Disc.',
            'SAC/HSN',
            'GST',
            'Taxable',
            'Tax',
            'Total',
          ],
        );
        final text = bodyText(builder);
        expect(text, containsAll(['999312', '999722', '9021']));
        expect(text, contains('GST summary'));
        expect(text, anyElement(contains('Place of supply')));
        expect([
          for (final e in builder.totalsRows) e.key,
        ], containsAll(['Taxable value', 'CGST', 'SGST']));
      }
    });

    test('money and quantity columns are right-aligned as printed, with or '
        'without GST', () {
      for (final invoice in [
        taxFreeReceipt(),
        sampleInvoice(type: InvoiceDocumentType.taxInvoice),
      ]) {
        final builder = InvoicePdf(
          clinic: clinic,
          patient: patient,
          invoice: invoice,
          theme: testTheme(),
        );
        final aligned = firstRowAlignments(builder);
        expect(aligned, hasLength(builder.lineColumns.length));
        expect(aligned.first, pw.Alignment.center, reason: '#');
        expect(aligned[2], pw.Alignment.center, reason: 'Tooth');
        for (final i in [3, 4, 5]) {
          expect(aligned[i], pw.Alignment.centerRight, reason: 'column $i');
        }
        expect(aligned.last, pw.Alignment.centerRight, reason: 'total');
      }
    });

    test('a 0% line of a taxable class is a 0% band, not exempt health '
        'care', () {
      final invoice = computeInvoiceTotals(
        sampleInvoice(type: InvoiceDocumentType.taxInvoice).copyWith(
          lines: [
            for (final l in sampleInvoice().lines)
              l.gstClass == GstClass.cosmeticTaxable
                  ? l.copyWith(taxRatePercent: 0)
                  : l,
          ],
        ),
      );
      final summary = summariseInvoiceGst(invoice);
      expect(summary.exemptTotal, const Money.rupees(1000));
      expect(summary.rows.map((r) => r.ratePercent), [0, 5]);
      final builder = InvoicePdf(
        clinic: clinic,
        patient: patient,
        invoice: invoice,
        theme: testTheme(),
      );
      final gst = builder.lineColumns.firstWhere((c) => c.header == 'GST');
      expect(
        [for (final r in invoice.lines.indexed) gst.cell(r)],
        ['Exempt', '0%', '5%'],
      );
    });
  });

  group('EstimatePdf', () {
    EstimatePdf estimatePdf(
      Estimate estimate, {
      Clinic? on,
      List<TreatmentPlanLine>? lines,
    }) => EstimatePdf(
      clinic: on ?? clinic,
      dentist: dentist,
      patient: patient,
      estimate: estimate,
      plan: lines == null ? null : samplePlan,
      planLines: lines ?? const [],
      theme: testTheme(),
    );
    List<String> headers<T>(List<DocColumn<T>> columns) => [
      for (final c in columns) c.header,
    ];

    test('an estimate with no line at a rate prints no GST column and no '
        'GSTIN, grouped by plan or flat', () async {
      for (final lines in [
        [...samplePlanLines, plannedWhitening],
        null,
      ]) {
        final builder = estimatePdf(whiteningEstimate(rate: 0), lines: lines);
        expect(builder.showsGst, isFalse);
        expect(builder.alternativesShowGst, isFalse);
        expect(builder.supplierGstin, isNull);
        expect(headerText(builder), mentionsNone(['GSTIN']));
        expect(
          headers(builder.planLineColumns(gst: false)),
          isNot(contains('GST')),
        );
        expect(headers(builder.estimateLineColumns), isNot(contains('GST')));
        expect(bodyText(builder), mentionsNone(['GST', 'Taxable', 'Exempt']));
        expect(firstRowAlignments(builder).last, pw.Alignment.centerRight);
        expectPdf(await builder.build());
      }
    });

    test('an estimate with a taxed line keeps its GST column, labelled by '
        "class, and the clinic's GSTIN", () {
      final builder = estimatePdf(
        whiteningEstimate(rate: 18),
        lines: [...samplePlanLines, plannedWhitening],
      );
      expect(builder.showsGst, isTrue);
      expect(builder.supplierGstin, clinic.gstin);
      expect(headerText(builder), contains('GSTIN: ${clinic.gstin}'));
      final text = bodyText(builder);
      expect(text, contains('GST'));
      expect(text, contains('Taxable'));
      final estimate = whiteningEstimate(rate: 18, goodsAtZero: true);
      final gst = estimatePdf(estimate).estimateLineColumns
          .firstWhere((c) => c.header == 'GST');
      expect(
        [for (final r in estimate.lines.indexed) gst.cell(r)],
        ['Exempt', 'Exempt', '18%', '0%'],
      );
    });

    test('a registered clinic marks a taxable alternative even when every '
        'planned line is exempt; an unregistered one does not', () {
      final lines = [...samplePlanLines, veneerAlternative];
      final registered = estimatePdf(sampleEstimate(), lines: lines);
      expect(registered.showsGst, isFalse);
      expect(registered.alternativesShowGst, isTrue);
      expect(registered.supplierGstin, clinic.gstin);
      final text = bodyText(registered);
      expect(text, contains('Taxable'));
      expect(text, anyElement(contains('Porcelain veneer')));

      final unregistered = estimatePdf(
        sampleEstimate(),
        on: unregisteredClinic,
        lines: lines,
      );
      expect(unregistered.alternativesShowGst, isFalse);
      expect(unregistered.supplierGstin, isNull);
      expect(bodyText(unregistered), mentionsNone(['GST', 'Taxable']));
    });
  });
}
