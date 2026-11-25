import 'dart:typed_data';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/core/share_files.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'billing_providers.dart';

/// Renders the invoice with [InvoicePdf] and shows it in [PdfPreviewPage]
/// (print built in; share through [sharePdfBytes], which deletes the staged
/// copy when the sheet closes). Fonts, clinic and payments come from the
/// providers; the dentist is the one frozen on the invoice at issue, so the
/// member operating the device never changes the printed registration
/// number. The render happens once per invoice version.
class InvoicePdfPage extends ConsumerWidget {
  /// Creates the page.
  const InvoicePdfPage({
    super.key,
    required this.patient,
    required this.invoice,
  });

  /// Billed patient.
  final Patient patient;

  /// Invoice to render (totals computed).
  final Invoice invoice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.strings;
    final fonts = ref.watch(documentFontsProvider);
    final clinic = ref.watch(currentClinicProvider);
    final payments = ref.watch(
      invoicePaymentsProvider((patientId: patient.id, invoiceId: invoice.id)),
    );
    final error = [fonts, clinic, payments].where((a) => a.hasError);
    if (error.isNotEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(invoice.number)),
        body: ErrorView(
          message: error.first.error.toString(),
          onRetry: () => ref.invalidate(documentFontsProvider),
        ),
      );
    }
    if (!fonts.hasValue || !clinic.hasValue || !payments.hasValue) {
      return LoadingScaffold(message: s.loading);
    }
    return PdfPreviewPage(
      title: invoice.number,
      fileName: '${invoice.number}.pdf',
      onShare: (bytes) => sharePdfBytes(
        bytes,
        fileName: '${invoice.number}.pdf',
        subject: invoice.number,
      ),
      builder: (_) => renderInvoicePdf(
        fonts: fonts.requireValue,
        clinic: clinic.requireValue,
        patient: patient,
        invoice: invoice,
        payments: payments.requireValue,
      ),
    );
  }
}

/// Builds the invoice PDF bytes from the invoice's frozen dentist fields.
Future<Uint8List> renderInvoicePdf({
  required DocumentFonts fonts,
  required Clinic clinic,
  required Patient patient,
  required Invoice invoice,
  List<Payment> payments = const [],
}) => InvoicePdf(
  clinic: clinic,
  patient: patient,
  invoice: invoice,
  payments: payments,
  theme: DocumentTheme(fonts: fonts),
).build();
