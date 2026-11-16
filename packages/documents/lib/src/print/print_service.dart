import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

/// Opens the platform print dialog for already-rendered PDF [bytes].
Future<void> printPdf(Uint8List bytes, {String name = 'Document'}) async {
  await Printing.layoutPdf(onLayout: (_) async => bytes, name: name);
}

/// Full-screen preview of a PDF with a print action and, when [onShare] is
/// given, a share action. Pass either pre-rendered [bytes] or a [builder]
/// callback that renders for the chosen page format.
///
/// printing's own share button is never offered: `Printing.sharePdf` writes
/// the file to the platform's temporary folder (`tmp/` on iOS,
/// `cache/share/` on Android), returns before the share sheet closes and
/// never deletes it, so the host app shares through [onShare] and cleans up
/// after itself.
class PdfPreviewPage extends StatelessWidget {
  /// Creates a preview page.
  const PdfPreviewPage({
    super.key,
    required this.title,
    this.bytes,
    this.builder,
    this.fileName,
    this.initialPageFormat,
    this.onShare,
  }) : assert(bytes != null || builder != null, 'Provide bytes or builder');

  /// App bar title.
  final String title;

  /// Pre-rendered PDF bytes.
  final Uint8List? bytes;

  /// Renders the PDF for a page format (used when [bytes] is null).
  final Future<Uint8List> Function(PdfPageFormat format)? builder;

  /// Name of the print job.
  final String? fileName;

  /// Initial paper size in the preview.
  final PdfPageFormat? initialPageFormat;

  /// Shares the rendered PDF; without it the preview has no share action.
  final Future<void> Function(Uint8List bytes)? onShare;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: PdfPreview(
      build: (format) async => bytes ?? await builder!(format),
      pdfFileName: fileName,
      initialPageFormat: initialPageFormat,
      canChangePageFormat: false,
      canChangeOrientation: false,
      canDebug: false,
      allowPrinting: true,
      allowSharing: false,
      actions: [
        if (onShare case final share?)
          PdfPreviewAction(
            icon: const Icon(Icons.share),
            onPressed: (_, build, format) async {
              try {
                await share(await build(format));
              } on Object catch (e, st) {
                FlutterError.reportError(
                  FlutterErrorDetails(
                    exception: e,
                    stack: st,
                    library: 'ampdent_documents',
                    context: ErrorDescription('while sharing a PDF'),
                  ),
                );
              }
            },
          ),
      ],
    ),
  );
}
