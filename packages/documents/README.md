# ampdent_documents

On-device PDF generation for the AmpDent dental platform, built on `pdf` and
`printing`.

Documents: invoice / receipt / tax invoice / invoice-cum-bill of supply,
versioned estimate, prescription (Rx with QR verification), procedure consent,
lab slip and the 72-hour patient record copy.

GST documents print SAC/HSN codes, rates, the GST summary, the place of
supply and the clinic's GSTIN. A receipt that charged no tax (an
unregistered clinic's) and an estimate with no line at a rate print none of
that (`invoiceShowsGst`, `estimateShowsGst` in `ampdent_core`). Both are
decided from the document, so such a receipt or estimate reprinted after
the clinic registers still shows no GST. An estimate's alternatives are not
stored on it, so their GST column follows the clinic's registration today.
Builders override `supplierGstin` for the letterhead; the GSTIN printed is
the clinic's current one, not frozen at issue.

Every document prints the clinic letterhead, the dentist's name,
qualifications and `Reg. No.` (DCI Code 3.4.1), page numbers, a generated-at
timestamp and a SHA-256 document hash of the content model.

Fonts: Noto Sans (Regular, Bold) plus Noto Sans Devanagari and Telugu as
fallbacks, under the SIL Open Font License (`assets/fonts/LICENSE-OFL.txt`).

```dart
final fonts = await DocumentFonts.load();
final theme = DocumentTheme(fonts: fonts);
final bytes = await InvoicePdf(
  clinic: clinic, patient: patient, invoice: invoice,
  payments: payments, theme: theme,
).build();
await printPdf(bytes, name: invoice.number);
```
