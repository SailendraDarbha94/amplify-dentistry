/// Guards the temporary-copy rules (README.md, "Where data lives"): files
/// for the share sheet are staged and deleted by `core/share_files.dart` and
/// `core/temp_files.dart`, and a picker's copy is discarded once stored. The
/// APIs that leave copies behind for good stay out of the code.
///
/// The tests read the sources from disk, so they run from the package root,
/// as `flutter test` does.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every Dart source under [roots], as path and text without comments, so a
/// doc comment may name a forbidden API but code may not.
Map<String, String> _sources(List<String> roots) => {
  for (final root in roots)
    for (final file
        in Directory(root)
            .listSync(recursive: true)
            .whereType<File>()
            .where(
              (f) => f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'),
            ))
      file.path: file
          .readAsStringSync()
          .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
          .replaceAll(RegExp(r'//[^\n]*'), ''),
};

void main() {
  final app = _sources(['lib']);
  final shared = _sources(['lib', '../../packages/documents/lib']);

  List<String> using(Map<String, String> sources, Pattern api) => [
    for (final MapEntry(:key, :value) in sources.entries)
      if (value.contains(api)) key,
  ];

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
