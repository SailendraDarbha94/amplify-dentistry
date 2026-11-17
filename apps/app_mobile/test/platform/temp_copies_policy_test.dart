/// Guards the temporary-copy rules (README.md, "Where data lives"): files
/// for the share sheet are staged and deleted by `core/share_files.dart` and
/// `core/temp_files.dart`, and a picker's copy is discarded once stored. The
/// APIs that leave copies behind for good stay out of the code.
///
/// The sources are read from disk (`test/helpers/dart_sources.dart`).
library;

import 'package:flutter_test/flutter_test.dart';

import '../helpers/dart_sources.dart';

void main() {
  final app = dartSources(['lib']);
  final shared = dartSources(['lib', '../../packages/documents/lib']);
  const using = sourcesUsing;

  test('the sources are where the test expects them', () {
    expect(app.keys, contains('lib/core/temp_files.dart'));
    expect(
      shared.keys,
      contains('../../packages/documents/lib/src/print/print_service.dart'),
    );
  });

  test('no XFile.fromData: share_plus leaves those in <temp>/<uuid>/', () {
    expect(using(app, 'XFile.fromData'), isEmpty);
  });

  test('no printing share: it leaves tmp/<name> and cache/share/<name>', () {
    expect(using(shared, 'Printing.sharePdf'), isEmpty);
    expect(using(shared, RegExp(r'allowSharing:\s*true')), isEmpty);
    expect(using(shared, 'PdfShareAction'), isEmpty);
    // PdfPreview offers printing's share unless told not to.
    for (final path in using(shared, RegExp(r'\bPdfPreview\('))) {
      expect(
        shared[path],
        matches(RegExp(r'allowSharing:\s*false')),
        reason: path,
      );
    }
  });

  test('only temp_files.dart knows the temporary directory', () {
    expect(using(app, 'getTemporaryDirectory'), ['lib/core/temp_files.dart']);
    expect(using(app, 'Directory.systemTemp'), isEmpty);
  });

  test('every image pick is discarded once stored', () {
    final picking = using(app, RegExp(r'\.pick(Image|MultiImage|Media)\('));
    expect(picking, isNotEmpty);
    for (final path in picking) {
      expect(app[path], contains('discardTemporaryCopy'), reason: path);
    }
  });
}
