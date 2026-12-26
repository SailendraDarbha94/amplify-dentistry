/// Where error reports wait until they can be sent: one small JSON file in
/// the store folder (`app_store.dart`), so a report outlives the launch it
/// happened in and no phone backup copies it. The app is offline first; a
/// report made with no network is sent on a later day.
library;

import 'dart:convert';
import 'dart:io';

import 'error_report.dart';

/// Keeps the reports that are waiting to be sent.
abstract class ErrorReportStore {
  /// The saved reports; empty when there are none or they cannot be read.
  Future<List<ErrorReport>> read();

  /// Replaces the saved reports with [reports].
  Future<void> write(List<ErrorReport> reports);
}

/// [ErrorReportStore] in memory, for tests and for a launch whose store
/// folder cannot be used.
class MemoryErrorReportStore implements ErrorReportStore {
  /// Creates a store holding [saved].
  MemoryErrorReportStore([List<ErrorReport> saved = const []])
    : saved = List.of(saved);

  /// What a file would hold.
  List<ErrorReport> saved;

  /// How often [write] ran.
  int writes = 0;

  @override
  Future<List<ErrorReport>> read() async => List.of(saved);

  @override
  Future<void> write(List<ErrorReport> reports) async {
    writes++;
    saved = List.of(reports);
  }
}

/// [ErrorReportStore] in `<store folder>/diagnostics/error-reports.json`.
class FileErrorReportStore implements ErrorReportStore {
  /// Creates a store under the folder [root] resolves to (the app's store
  /// folder).
  FileErrorReportStore(this._root);

  /// Folder inside the store folder.
  static const String folder = 'diagnostics';

  /// The file's name.
  static const String fileName = 'error-reports.json';

  /// Version of the file's layout.
  static const int version = 1;

  final Future<Directory> Function() _root;

  Future<File> _file() async =>
      File('${(await _root()).path}/$folder/$fileName');

  /// A missing, unreadable or damaged file reads as no reports; whatever in
  /// it is not a report is skipped ([ErrorReport.fromJson]).
  @override
  Future<List<ErrorReport>> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return const [];
      final json = jsonDecode(await file.readAsString());
      if (json is! Map || json['reports'] is! List) return const [];
      return [
        for (final entry in json['reports'] as List)
          ?ErrorReport.fromJson(entry),
      ];
    } on Object {
      return const [];
    }
  }

  /// Writes beside the file and renames over it, so a launch never reads
  /// half a file. With nothing to keep, the file is deleted.
  @override
  Future<void> write(List<ErrorReport> reports) async {
    final file = await _file();
    if (reports.isEmpty) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    final next = File('${file.path}.next');
    await next.writeAsString(
      jsonEncode({
        'version': version,
        'reports': [for (final report in reports) report.toJson()],
      }),
      flush: true,
    );
    await next.rename(file.path);
  }
}
