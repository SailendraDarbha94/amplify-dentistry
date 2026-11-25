import 'package:ampdent_core/ampdent_core.dart';
import 'package:pdf/widgets.dart' as pw;

import '../hash/document_hash.dart';
import '../text/formatters.dart';
import '../text/indian_number_words.dart';
import '../theme/document_theme.dart';
import '../theme/document_widgets.dart';
import 'document_builder.dart';
import 'invoice_gst_summary.dart';

/// Receipt / tax invoice / invoice-cum-bill of supply / bill of supply.
///
/// A GST document shows the line table with SAC/HSN and GST columns, a GST
/// summary grouped by rate with the CGST/SGST split and the exempt total,
/// the place of supply and the clinic's GSTIN. A receipt that charged no
/// tax (an unregistered clinic's, see `invoiceShowsGst`) shows none of
/// that: its lines, totals and payments only. Every document prints the
/// amount in words, payments received and the balance. Draft-numbered
/// invoices get a `DRAFT` watermark; an invoice-cum-bill of supply carries
/// the Rule 46A notice.
///
/// The dentist in the letterhead and signature box is the one frozen on the
/// invoice at issue (`Invoice.dentistName` and friends), never the member
/// operating the device, so a receptionist reprinting a receipt still prints
/// the treating dentist's registration number (DCI Code 3.4.1).
class InvoicePdf extends DocumentBuilder {
  /// Creates the builder. [payments] are the payments applied to this
  /// invoice; when omitted only `invoice.amountPaid` is shown.
  InvoicePdf({
    required super.clinic,
    required this.patient,
    required this.invoice,
    this.payments = const [],
    required super.theme,
  });

  /// The billed patient.
  final Patient patient;

  /// The invoice (totals already computed with `computeInvoiceTotals`).
  final Invoice invoice;

  /// Payments received against the invoice.
  final List<Payment> payments;

  /// GST summary derived from the invoice lines.
  late final GstSummary gstSummary = summariseInvoiceGst(invoice);

  /// Whether this document shows GST at all (`invoiceShowsGst`).
  bool get showsGst => invoiceShowsGst(invoice);

  /// A receipt was issued by a clinic that was not GST registered, so it
  /// never carries a GSTIN, whatever the clinic's registration today.
  @override
  String? get supplierGstin =>
      invoice.documentType == InvoiceDocumentType.receipt
      ? null
      : super.supplierGstin;

  /// The treating dentist frozen on the invoice; null for a draft that was
  /// never issued.
  @override
  Signatory? get signatory => Signatory.invoiceDentist(invoice);

  @override
  String get title => invoiceTitle(invoice.documentType);

  @override
  String? get subtitle =>
      'No. ${invoice.number}  |  ${formatDate(invoice.issuedAt)}';

  @override
  String get documentHash => documentContentHash(invoice.toJson());

  @override
  String? get watermark => invoice.isDraftNumber
      ? 'DRAFT'
      : invoice.status == InvoiceStatus.voided
      ? 'VOID'
      : null;

  @override
  String? get footerNote => (signatory?.hasRegistration ?? false)
      ? 'Registration number printed under DCI Code of Ethics 3.4.1. '
            'Computer-generated document.'
      : 'Computer-generated document.';

  @override
  String get suggestedFileName =>
      '${title.replaceAll(' ', '_')}_${invoice.number}.pdf';

  @override
  List<pw.Widget> buildBody(pw.Context context) {
    final asOf = invoice.issuedAt;
    return [
      _parties(asOf),
      pw.SizedBox(height: 8),
      _linesTable(),
      pw.SizedBox(height: 8),
      if (showsGst) ...[_gstSummaryTable(), pw.SizedBox(height: 6)],
      _totals(),
      pw.SizedBox(height: 4),
      pw.Text(
        'Amount in words: ${rupeesInWords(invoice.grandTotal)}',
        style: theme.boldStyle,
      ),
      if (payments.isNotEmpty) ...[
        DocumentWidgets.section(theme, 'Payments received'),
        _paymentsTable(),
      ],
      if (invoice.documentType == InvoiceDocumentType.invoiceCumBillOfSupply)
        DocumentWidgets.noteBox(theme, rule46ANote),
      if (invoice.notes != null && invoice.notes!.isNotEmpty)
        DocumentWidgets.noteBox(theme, invoice.notes!),
      if (invoice.status == InvoiceStatus.voided)
        DocumentWidgets.noteBox(
          theme,
          'VOIDED${invoice.voidReason == null ? '' : ': ${invoice.voidReason}'}',
        ),
      pw.SizedBox(height: 18),
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.end,
        children: [
          DocumentWidgets.signatureBox(
            theme,
            caption: 'For ${clinic.name}',
            lines: [
              if (signatory != null) ...[
                theme.signatoryNameLine(signatory!),
                theme.signatoryRegistrationLine(signatory!),
              ],
            ],
          ),
        ],
      ),
    ];
  }

  pw.Widget _parties(DateTime asOf) => DocumentWidgets.infoColumns(
    theme,
    left: [
      MapEntry('Billed to', patient.displayName),
      MapEntry('Patient No.', patient.patientNumber),
      MapEntry('Age / Sex', formatAgeSex(patient, asOf)),
      MapEntry('Phone', patient.phone),
      MapEntry('Address', formatPatientAddress(patient)),
    ],
    right: [
      MapEntry('Document', title),
      MapEntry('Number', invoice.number),
      MapEntry('Date', formatDate(invoice.issuedAt)),
      MapEntry('Status', humanizeEnumName(invoice.status.name)),
      if (showsGst)
        MapEntry(
          'Place of supply',
          '${clinic.city} (State code ${clinic.stateCode})',
        ),
    ],
  );

  /// The line table's columns. Without GST ([showsGst] false) the SAC/HSN,
  /// GST, taxable value and tax columns are left out and the line total is
  /// the amount.
  List<DocColumn<(int, InvoiceLine)>> get lineColumns => [
    DocColumn('#', (r) => '${r.$1 + 1}', align: ColumnAlign.center),
    DocColumn('Description', (r) => r.$2.description),
    DocColumn(
      'Tooth',
      (r) => r.$2.tooth == null ? '-' : formatTooth(r.$2.tooth!, notation),
      align: ColumnAlign.center,
    ),
    DocColumn('Qty', (r) => '${r.$2.quantity}', align: ColumnAlign.right),
    DocColumn(
      'Rate',
      (r) => r.$2.unitPrice.format(symbol: false),
      align: ColumnAlign.right,
    ),
    DocColumn(
      'Disc.',
      (r) => r.$2.discount.isZero ? '-' : r.$2.discount.format(symbol: false),
      align: ColumnAlign.right,
    ),
    if (showsGst) ...[
      DocColumn('SAC/HSN', (r) => r.$2.sacHsnCode, align: ColumnAlign.center),
      DocColumn(
        'GST',
        (r) =>
            r.$2.gstClass == GstClass.exemptHealthcare &&
                r.$2.taxRatePercent == 0
            ? 'Exempt'
            : formatPercent(r.$2.taxRatePercent),
        align: ColumnAlign.center,
      ),
      DocColumn(
        'Taxable',
        (r) => r.$2.taxableValue.format(symbol: false),
        align: ColumnAlign.right,
      ),
      DocColumn(
        'Tax',
        (r) =>
            r.$2.taxAmount.isZero ? '-' : r.$2.taxAmount.format(symbol: false),
        align: ColumnAlign.right,
      ),
      DocColumn(
        'Total',
        (r) => r.$2.lineTotal.format(symbol: false),
        align: ColumnAlign.right,
      ),
    ] else
      DocColumn(
        'Amount',
        (r) => r.$2.lineTotal.format(symbol: false),
        align: ColumnAlign.right,
      ),
  ];

  pw.Widget _linesTable() => DocumentWidgets.columnsTable(
    theme,
    columns: lineColumns,
    rows: invoice.lines.indexed,
    columnWidths: const {1: pw.FlexColumnWidth()},
  );

  pw.Widget _gstSummaryTable() {
    final rows = <List<String>>[
      for (final row in gstSummary.rows)
        [
          formatPercent(row.ratePercent),
          row.taxableValue.format(symbol: false),
          'CGST ${formatPercent(row.halfRatePercent)}',
          row.cgst.format(symbol: false),
          'SGST ${formatPercent(row.halfRatePercent)}',
          row.sgst.format(symbol: false),
          row.totalTax.format(symbol: false),
        ],
      if (!gstSummary.exemptTotal.isZero || gstSummary.rows.isEmpty)
        [
          'Exempt (SAC 999312)',
          gstSummary.exemptTotal.format(symbol: false),
          '-',
          '-',
          '-',
          '-',
          '0.00',
        ],
    ];
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('GST summary', style: theme.sectionStyle),
        pw.SizedBox(height: 3),
        DocumentWidgets.table(
          theme,
          headers: const [
            'Rate',
            'Taxable value',
            'CGST',
            'Amount',
            'SGST',
            'Amount',
            'Total tax',
          ],
          rows: rows,
          rightAligned: const {1, 3, 5, 6},
          columnWidths: const {0: pw.FlexColumnWidth()},
        ),
      ],
    );
  }

  /// The totals block, label then value. Without GST ([showsGst] false)
  /// there is no taxable value and no CGST/SGST.
  List<MapEntry<String, String>> get totalsRows {
    final paid = payments.isEmpty
        ? invoice.amountPaid
        : payments.map((p) => p.isRefund ? -p.amount : p.amount).total;
    final balance = invoice.grandTotal - paid;
    return [
      MapEntry('Subtotal', formatMoney(invoice.subtotal)),
      if (!invoice.discountTotal.isZero)
        MapEntry('Discount', '- ${formatMoney(invoice.discountTotal)}'),
      if (showsGst)
        MapEntry('Taxable value', formatMoney(invoice.taxableTotal)),
      if (showsGst && gstSummary.hasTaxableLines) ...[
        MapEntry('CGST', formatMoney(gstSummary.cgstTotal)),
        MapEntry('SGST', formatMoney(gstSummary.sgstTotal)),
      ],
      MapEntry('Grand total', formatMoney(invoice.grandTotal)),
      MapEntry('Paid', formatMoney(paid)),
      MapEntry('Balance due', formatMoney(balance)),
    ];
  }

  pw.Widget _totals() => DocumentWidgets.totals(
    theme,
    totalsRows,
    emphasisLabels: const {'Grand total', 'Balance due'},
  );

  pw.Widget _paymentsTable() => DocumentWidgets.table(
    theme,
    headers: const ['Date', 'Method', 'Reference', 'Received by', 'Amount'],
    rows: [
      for (final p in payments)
        [
          formatDateTime(p.receivedAt),
          _methodLabel(p),
          p.reference ?? '-',
          p.receivedBy,
          (p.isRefund ? -p.amount : p.amount).format(symbol: false),
        ],
    ],
    rightAligned: const {4},
    columnWidths: const {2: pw.FlexColumnWidth()},
  );

  String _methodLabel(Payment p) {
    final method = formatPaymentMethod(p.method);
    final card = p.cardLast4 == null
        ? ''
        : ' ${p.cardBrand ?? ''} ****${p.cardLast4}'.trimRight();
    return '$method$card${p.isRefund ? ' (refund)' : ''}';
  }
}
