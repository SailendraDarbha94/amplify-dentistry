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
priced on it, so their GST column follows whether the clinic had a GSTIN
when it was issued (`EstimatePlanSnapshot.clinicGstRegistered`; the
clinic's registration today for an estimate that stores no plan).
Builders override `supplierGstin` for the letterhead; the GSTIN printed is
the clinic's current one, not frozen at issue.

An estimate is the document the patient was given: it prints the lines,
prices and GST stored on it, whatever has happened to its plan since
(`EstimatePdf.printedPlan`):

1. An estimate stores the plan it was issued from (`Estimate.planSnapshot`:
   the plan title, the phases, every plan line and the alternatives). It
   prints from that, grouped by phase with the alternatives, and never
   looks at the plan as it is now.
2. An estimate issued before that was stored (schema v6 and earlier) has
   only its own priced lines and the hash of the plan lines it came from.
   The plan's lines as they are now are drawn, grouped, only while they
   still hash to its `planSnapshotHash`, which proves they are the lines it
   was issued from; phase names, notes and the plan title are not in that
   hash and print as they are today.
3. Such an estimate whose plan has changed since, such as an older version,
   lists its own lines flat: it stores no phase and no alternative.

The patient's signature is recorded on the plan together with the estimate
it was given on (`TreatmentPlan.acceptedEstimateId`). Only that version
prints the signer and the time (`estimateSignedByPatient`). A version
replaced before the signature, one issued after it, a draft and another
plan's estimate keep the blank signature line they were issued with. On a
plan signed before the estimate was recorded, the signed version is worked
out from every estimate of the plan, passed as `planEstimates`: the latest
that had been issued when the plan was accepted (`acceptedEstimateOf` in
`ampdent_core`).

`package:ampdent_documents/testing.dart` reads the text a builder lays out
(`bodyText`, `headerText`), for tests in this package and in the app.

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
