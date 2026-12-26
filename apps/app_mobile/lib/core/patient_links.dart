/// How a document (invoice, receipt, prescription, estimate) reaches the
/// patient.
///
/// The `*_LINK` message templates carry a link to a page where the patient
/// opens the document after signing in. No such page is hosted yet, so a
/// message with that link gives the patient nothing to open. Until
/// [patientLinksLiveProvider] is true the app hands over the PDF itself
/// through the share sheet and offers no link message anywhere.
library;

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'share_files.dart';

/// Whether the pages behind the document links exist. Turn it on in the same
/// change that hosts them, after the three link builders (`invoiceLinkUrl`,
/// `prescriptionLink`, `pendingPortalLink`) point at those pages.
final Provider<bool> patientLinksLiveProvider = Provider<bool>((ref) => false);

/// Hands a rendered PDF to the share sheet.
typedef PdfSharer = Future<void> Function(
  Uint8List bytes, {
  required String fileName,
  String? subject,
});

/// [sharePdfBytes] in production; override in tests.
final Provider<PdfSharer> pdfSharerProvider = Provider<PdfSharer>(
  (ref) => sharePdfBytes,
);

/// Label of every button that sends a document as a PDF. It names WhatsApp
/// because that is where most dentists look for it; the share sheet offers
/// the phone's other apps too.
const String sendPdfLabel = 'Send PDF (WhatsApp or other app)';
