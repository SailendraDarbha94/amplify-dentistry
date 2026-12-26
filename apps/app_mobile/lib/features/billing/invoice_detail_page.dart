import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/patient_links.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/recall/patient_messenger.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'billing_actions.dart';
import 'billing_providers.dart';
import 'billing_strings.dart';
import 'invoice_pdf_page.dart';
import 'invoices_tab.dart';
import 'new_invoice_page.dart';
import 'payment_sheet.dart';
import 'refund_sheet.dart';

/// One invoice: header, lines, totals, payments and the actions (record
/// payment, refund, PDF preview with print/share, the PDF to the patient (or
/// the WhatsApp link once patient pages exist), void with reason). With [openPdf] the PDF preview opens on top right away.
class InvoiceDetailPage extends ConsumerStatefulWidget {
  /// Creates the page.
  const InvoiceDetailPage({
    super.key,
    required this.patientId,
    required this.invoiceId,
    this.openPdf = false,
  });

  /// The patient.
  final String patientId;

  /// The invoice.
  final String invoiceId;

  /// Push the PDF preview as soon as the invoice has loaded.
  final bool openPdf;

  @override
  ConsumerState<InvoiceDetailPage> createState() => _InvoiceDetailPageState();
}

class _InvoiceDetailPageState extends ConsumerState<InvoiceDetailPage> {
  bool _pdfOpened = false;
  bool _sharing = false;

  InvoiceRef get _ref =>
      (patientId: widget.patientId, invoiceId: widget.invoiceId);

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final invoice = ref.watch(invoiceProvider(_ref));
    final patient = ref.watch(billingPatientProvider(widget.patientId));
    if (invoice.hasError) {
      return Scaffold(
        appBar: AppBar(),
        body: ErrorView(message: invoice.error.toString()),
      );
    }
    if (!invoice.hasValue || !patient.hasValue) {
      return LoadingScaffold(message: s.loading);
    }
    final inv = invoice.requireValue;
    final p = patient.requireValue;
    if (inv == null || p == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const ErrorView(message: 'Invoice not found'),
      );
    }
    if (widget.openPdf && !_pdfOpened) {
      _pdfOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openPdf(p, inv);
      });
    }
    final payments = ref.watch(invoicePaymentsProvider(_ref)).value ?? const [];
    // Watched here so the clinic stream is live when the send button is
    // tapped (an unwatched stream provider stays loading).
    final clinic = ref.watch(currentClinicProvider).value;
    final notation = ref.watch(notationProvider);
    final open =
        inv.status == InvoiceStatus.issued ||
        inv.status == InvoiceStatus.partiallyPaid;
    final canRefund =
        inv.status != InvoiceStatus.voided &&
        inv.amountPaid > const Money.zero();
    return Scaffold(
      appBar: AppBar(
        title: Text(inv.number),
        actions: [
          IconButton(
            key: const ValueKey('invoice-pdf'),
            tooltip: BillingStrings.previewPdf,
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: () => _openPdf(p, inv),
          ),
          if (inv.status != InvoiceStatus.voided)
            IconButton(
              key: const ValueKey('invoice-void'),
              tooltip: BillingStrings.voidInvoice,
              icon: const Icon(Icons.block_outlined),
              onPressed: () => _void(inv),
            ),
        ],
      ),
      body: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          _Header(invoice: inv, patient: p),
          const SizedBox(height: AppSpacing.md),
          SectionCard(
            title: BillingStrings.linesTitle,
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Column(
              children: [
                for (final l in inv.lines)
                  ListTile(
                    dense: true,
                    title: Text(l.description),
                    subtitle: _lineDetails(s, notation, inv, l),
                    trailing: MoneyText(
                      AppFormat.money(l.lineTotal),
                      emphasis: MoneyEmphasis.strong,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          InvoiceTotalsCard(invoice: inv),
          const SizedBox(height: AppSpacing.md),
          SectionCard(
            title: s.payment,
            trailing: MoneyText(
              AppFormat.money(inv.amountPaid),
              emphasis: MoneyEmphasis.strong,
            ),
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: payments.isEmpty
                ? Padding(
                    padding: AppSpacing.horizontalGutter,
                    child: Text(s.nothingHere),
                  )
                : Column(
                    children: [
                      for (final pay in payments)
                        ListTile(
                          key: ValueKey('invoice-payment-${pay.id}'),
                          dense: true,
                          leading: Icon(
                            pay.isRefund
                                ? Icons.undo_outlined
                                : Icons.payments_outlined,
                          ),
                          title: Text(
                            '${pay.isRefund ? BillingStrings.refund : s.payment}'
                            ' - ${BillingStrings.paymentMethodLabel(pay.method)}'
                            '${pay.cardLast4 == null ? '' : ' **** ${pay.cardLast4}'}',
                          ),
                          subtitle: Text(
                            [
                              AppFormat.dateTime(pay.receivedAt),
                              if (pay.reference != null) pay.reference!,
                              if (pay.note != null) pay.note!,
                            ].join(' - '),
                          ),
                          trailing: MoneyText(
                            AppFormat.money(
                              pay.isRefund ? -pay.amount : pay.amount,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          if (inv.notes != null) ...[
            const SizedBox(height: AppSpacing.md),
            SectionCard(title: s.notes, child: Text(inv.notes!)),
          ],
          if (inv.voidReason != null) ...[
            const SizedBox(height: AppSpacing.md),
            SectionCard(
              title: BillingStrings.voidReason,
              child: Text(inv.voidReason!),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              if (ref.watch(patientLinksLiveProvider))
                OutlinedButton.icon(
                  key: const ValueKey('invoice-send'),
                  onPressed: clinic == null
                      ? null
                      : () => _sendLink(clinic, p, inv, payments),
                  icon: const Icon(Icons.chat_outlined),
                  label: Text(BillingStrings.sendLink),
                )
              else
                OutlinedButton.icon(
                  key: const ValueKey('invoice-share-pdf'),
                  onPressed: clinic == null || _sharing
                      ? null
                      : () => _sharePdf(clinic, p, inv),
                  icon: const Icon(Icons.share_outlined),
                  label: const Text(sendPdfLabel),
                ),
              if (canRefund)
                OutlinedButton.icon(
                  key: const ValueKey('invoice-refund'),
                  onPressed: () => RefundSheet.show(
                    context,
                    patient: p,
                    invoice: inv,
                    maxAmount: inv.amountPaid,
                  ),
                  icon: const Icon(Icons.undo_outlined),
                  label: Text(BillingStrings.refund),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
      bottomNavigationBar: open
          ? SafeArea(
              child: Padding(
                padding: AppSpacing.screenPadding,
                child: BigActionButton(
                  key: const ValueKey('invoice-pay'),
                  label:
                      '${BillingStrings.recordPayment} '
                      '(${AppFormat.money(inv.balance)})',
                  icon: Icons.payments_outlined,
                  onPressed: () async {
                    final paid = await RecordPaymentSheet.show(
                      context,
                      patient: p,
                      invoice: inv,
                      defaultAmount: inv.balance,
                    );
                    if (paid != null && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(BillingStrings.paymentRecorded)),
                      );
                    }
                  },
                ),
              ),
            )
          : null,
    );
  }

  void _openPdf(Patient patient, Invoice invoice) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => InvoicePdfPage(patient: patient, invoice: invoice),
      ),
    );
  }

  Future<void> _void(Invoice invoice) async {
    final reason = await VoidReasonSheet.show(
      context,
      invoiceNumber: invoice.number,
    );
    if (reason == null || !mounted) return;
    try {
      await InvoiceIssuer(
        billing: ref.read(billingRepositoryProvider),
        ctx: ref.read(actorContextProvider),
      ).voidInvoice(invoice.id, reason: reason, at: ref.read(clockProvider)());
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(BillingStrings.invoiceVoided)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  /// Renders the invoice as its preview does, payments included, and hands
  /// the PDF to the share sheet. The payments are read here so the document
  /// never goes out from a list that is still loading.
  Future<void> _sharePdf(
    Clinic clinic,
    Patient patient,
    Invoice invoice,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.strings.somethingWentWrong;
    setState(() => _sharing = true);
    try {
      final fonts = await ref.read(documentFontsProvider.future);
      final payments = await ref
          .read(billingRepositoryProvider)
          .paymentsForInvoice(invoice.id);
      final bytes = await renderInvoicePdf(
        fonts: fonts,
        clinic: clinic,
        patient: patient,
        invoice: invoice,
        payments: payments,
      );
      await ref.read(pdfSharerProvider)(
        bytes,
        fileName: '${invoice.number}.pdf',
        subject: invoice.number,
      );
    } on Object catch (e) {
      const Logger('billing').warning('sharing an invoice failed', error: e);
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  /// Sends the INVOICE_LINK / RECEIPT_LINK message through the shared
  /// [PatientMessenger]: opt-in check ([documentSendDecision]), guardian
  /// routing for minors, and the message-log row closed as `sent` or
  /// `cancelled` depending on whether WhatsApp opened. The body carries only
  /// the number, amount and link.
  Future<void> _sendLink(
    Clinic clinic,
    Patient patient,
    Invoice invoice,
    List<Payment> payments,
  ) async {
    try {
      final now = ref.read(clockProvider)();
      final request = documentLinkRequest(
        clinic: clinic,
        patient: patient,
        invoice: invoice,
        lastPayment: payments.where((p) => !p.isRefund).lastOrNull,
        now: now,
      );
      final result = await ref
          .read(patientMessengerProvider)
          .send(
            patient: patient,
            clinic: clinic,
            template: request.template,
            variables: request.variables,
            decide: documentSendDecision,
          );
      if (!mounted) return;
      final text = !result.decision.allowed
          ? sendDenialText(result.decision.reason)
          : result.queued
          ? MobileStrings.queuedForDelivery
          : result.launched
          ? BillingStrings.linkSent
          : BillingStrings.couldNotOpenApp;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }
}

/// The detail line under an invoice line: tooth, SAC/HSN and GST (only on
/// an invoice that shows GST, `invoiceShowsGst`) and discount; null when
/// there is none, so the tile keeps one line.
Widget? _lineDetails(
  AppStrings s,
  ToothNotation notation,
  Invoice inv,
  InvoiceLine l,
) {
  final parts = [
    if (l.tooth != null) '${s.tooth} ${notation.format(l.tooth!)}',
    if (invoiceShowsGst(inv)) ...[
      '${BillingStrings.sacHsn} ${l.sacHsnCode}',
      '${s.gst} ${BillingStrings.gstClassLabel(l.gstClass)} '
          '${AppFormat.percent(l.taxRatePercent)}',
    ],
    if (!l.discount.isZero) '${s.discount} ${AppFormat.money(l.discount)}',
  ];
  return parts.isEmpty ? null : Text(parts.join(' - '));
}

class _Header extends StatelessWidget {
  const _Header({required this.invoice, required this.patient});

  final Invoice invoice;
  final Patient patient;

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return SectionCard(
      title: BillingStrings.documentTypeLabel(invoice.documentType),
      subtitle: patient.displayName,
      trailing: StatusBadge(
        key: const ValueKey('invoice-status'),
        label: BillingStrings.invoiceStatusLabel(invoice.status),
        tone: invoiceStatusTone(invoice.status),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LabeledValue(
            label: 'Issued on',
            value: AppFormat.dateTime(invoice.issuedAt),
            dense: true,
          ),
          LabeledValue(
            label: s.balance,
            value: '',
            valueWidget: MoneyText(
              key: const ValueKey('invoice-balance'),
              AppFormat.money(invoice.balance),
              emphasis: MoneyEmphasis.hero,
              color: invoice.balance > const Money.zero()
                  ? AppColors.of(context).danger
                  : AppColors.of(context).success,
            ),
          ),
          if (invoice.isDraftNumber)
            Text(
              'Draft number: the final number is assigned on first sync.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}
