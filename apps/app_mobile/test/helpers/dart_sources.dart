/// Source scans for the policy tests (`test/platform/*_policy_test.dart` and
/// the policy group of `test/platform/image_metadata_test.dart`). They read
/// the sources from disk, so they run from the package root, as
/// `flutter test` does.
library;

import 'dart:io';

/// Every Dart source under [roots], as path and text without comments, so a
/// doc comment may name a forbidden API but code may not.
Map<String, String> dartSources(List<String> roots) => {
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

/// The paths in [sources] whose text matches [api].
List<String> sourcesUsing(Map<String, String> sources, Pattern api) => [
  for (final MapEntry(:key, :value) in sources.entries)
    if (value.contains(api)) key,
];
