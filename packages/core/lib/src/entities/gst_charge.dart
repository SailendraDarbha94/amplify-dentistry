/// What a clinic charges and prints for GST. A clinic without a GSTIN is
/// not GST registered and may not collect any amount as tax (CGST Act
/// s.32(1)): every line it bills is charged 0% and its documents are
/// receipts. A registered clinic charges the rate its [GstRateTable] holds
/// for the line's class. A composition-scheme clinic (registered, but
/// barred from collecting tax by s.10(4)) cannot be expressed yet.
///
/// The rate a document charges, and any screen previewing it, comes only
/// from [gstPercentCharged] or [gstPercentChargedOrNull]; the table alone is
/// the rate history a registered clinic charges from.
library;

import '../money/money.dart';
import 'billing.dart';
import 'estimate.dart';

/// The GST percent a clinic charges on a line of [gstClass] at [at]: the
/// rate in force in [rates] when [clinicGstRegistered], 0 when not. Throws a
/// [StateError] when a registered clinic has no rate in force for the
/// class, so nothing is billed at a guessed rate.
num gstPercentCharged(
  GstRateTable rates,
  GstClass gstClass, {
  required bool clinicGstRegistered,
  required DateTime at,
}) => clinicGstRegistered ? rates.rateFor(gstClass, at: at).ratePercent : 0;

/// [gstPercentCharged] for a screen that shows the rate: null instead of a
/// throw when a registered clinic has no rate in force for the class.
num? gstPercentChargedOrNull(
  GstRateTable rates,
  GstClass gstClass, {
  required bool clinicGstRegistered,
  required DateTime at,
}) => clinicGstRegistered ? rates.rateAt(gstClass, at: at)?.ratePercent : 0;

/// Picks the GST document type: unregistered clinics issue receipts; a
/// registered clinic issues a bill of supply for exempt-only lines, a tax
/// invoice for taxable-only lines, and an invoice-cum-bill of supply when
/// both kinds are present (CGST Rule 46A).
InvoiceDocumentType suggestDocumentType({
  required bool clinicGstRegistered,
  required Iterable<GstClass> lineClasses,
}) {
  if (!clinicGstRegistered) return InvoiceDocumentType.receipt;
  var anyExempt = false;
  var anyTaxable = false;
  for (final c in lineClasses) {
    if (c == GstClass.exemptHealthcare) {
      anyExempt = true;
    } else {
      anyTaxable = true;
    }
  }
  if (anyExempt && anyTaxable) {
    return InvoiceDocumentType.invoiceCumBillOfSupply;
  }
  if (anyTaxable) return InvoiceDocumentType.taxInvoice;
  return InvoiceDocumentType.billOfSupply;
}

/// Whether [invoice] shows GST (rates, SAC/HSN codes, a GST summary, the
/// place of supply): every GST document does, and so does a receipt that
/// an older build issued with tax, so its printed totals still add up. A
/// receipt that charged none shows nothing about GST, and no GSTIN.
/// Decided from the invoice alone, so a receipt reprinted after the clinic
/// registers stays a receipt without GST. (A GST document prints the
/// clinic's GSTIN as it is today; the GSTIN is not frozen at issue.)
bool invoiceShowsGst(Invoice invoice) =>
    invoice.documentType != InvoiceDocumentType.receipt ||
    invoice.lines.any((l) => l.taxRatePercent != 0);

/// Whether [estimate] shows GST: only when a line carries a rate. An
/// estimate of an unregistered clinic, or one with exempt lines only, shows
/// none. Decided from the estimate alone, as [invoiceShowsGst] is.
bool estimateShowsGst(Estimate estimate) =>
    estimate.lines.any((l) => l.taxRatePercent != 0);

/// How much more GST the clinic would charge today on [estimate]'s lines
/// than the estimate carried: a taxable line quoted at 0% before the clinic
/// had a GSTIN, or a rate raised since. Zero when nothing rose. A nonzero
/// rise means the estimate understates what the patient will pay, so a new
/// version, with its reason, must come before acceptance or treatment (DCI
/// Code 5.7.1). A lower rate, a class with no rate in force and a fully
/// discounted line add nothing. Uses the same rule billing charges by
/// ([gstPercentChargedOrNull]) and the same per-line rounding.
Money gstRiseSinceEstimate(
  Estimate estimate,
  GstRateTable rates, {
  required bool clinicGstRegistered,
  required DateTime at,
}) {
  var rise = const Money.zero();
  for (final l in estimate.lines) {
    final today = gstPercentChargedOrNull(
      rates,
      l.gstClass,
      clinicGstRegistered: clinicGstRegistered,
      at: at,
    );
    if (today == null || today <= l.taxRatePercent) continue;
    final taxable = l.unitFee.times(l.quantity) - l.discount;
    rise += taxable.percent(today) - taxable.percent(l.taxRatePercent);
  }
  return rise;
}
