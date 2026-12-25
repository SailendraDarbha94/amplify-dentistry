/// Test support for code that prints with `ampdent_documents`: reads the
/// strings a builder lays out. The saved PDF compresses its text, so the
/// bytes are not searchable. Import from tests only.
library;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'src/builders/document_builder.dart';

/// Strings under [widget], in layout order.
List<String> laidOutText(pw.Widget widget) {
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

/// The widgets [builder] lays out in its body.
List<pw.Widget> laidOutBody(DocumentBuilder builder) =>
    builder.buildBody(pw.Context(document: PdfDocument()));

/// Every string [builder] lays out in its body.
List<String> bodyText(DocumentBuilder builder) => [
  for (final w in laidOutBody(builder)) ...laidOutText(w),
];

/// Every string of the letterhead [builder]'s pages lay out.
List<String> headerText(DocumentBuilder builder) {
  final page = builder.buildPages().single as pw.MultiPage;
  final doc = PdfDocument();
  return laidOutText(
    page.header!(pw.Context(document: doc, page: PdfPage(doc))),
  );
}
