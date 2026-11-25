/// The launch sweep: deletes the temporary copies the app and its plugins
/// leave behind when a share, a pick or the process itself ends early, and
/// the ones builds before the cleanup never deleted.
///
/// It looks only directly inside the temporary roots ([temporaryRoots]) and
/// only at names this app or one of its plugins writes ([temporaryCopyRules]);
/// every other entry, and anything in the store folder, is left alone. An
/// entry changed less than [temporaryCopyMinAge] ago waits for a later
/// launch: on Android a share target can still be reading share_plus's or
/// printing's copy after the share sheet closed, and a camera app can
/// outlive this process.
library;

import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter/foundation.dart';

import 'temp_files.dart';

const Logger _log = Logger('temp-sweep');

/// How long an entry must have been left alone before the sweep deletes it.
const Duration temporaryCopyMinAge = Duration(minutes: 10);

/// One kind of temporary copy, by the name it has directly inside a
/// temporary root.
@immutable
class TemporaryCopyRule {
  /// Creates a rule.
  const TemporaryCopyRule(
    this.pattern, {
    required this.writer,
    this.type,
    this.contents = false,
  });

  /// Matches the entry's name.
  final String pattern;

  /// Who writes it (documentation and test names).
  final String writer;

  /// The entry must be of this type; any type when null. A link of the
  /// right name always matches: deleting it never follows it.
  final FileSystemEntityType? type;

  /// Whether the entry is a folder that holds the copies (each entry in it
  /// is swept on its own and the folder is removed once empty) rather than a
  /// copy itself.
  final bool contents;

  /// Whether this rule covers an entry named [name] of [entryType].
  bool matches(String name, FileSystemEntityType entryType) =>
      (type == null ||
          type == entryType ||
          entryType == FileSystemEntityType.link) &&
      RegExp(pattern).hasMatch(name);
}

const FileSystemEntityType _dir = FileSystemEntityType.directory;
const FileSystemEntityType _file = FileSystemEntityType.file;
const String _uuid =
    '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    '[0-9a-fA-F]{12}';

/// Every temporary copy the sweep knows, as named directly inside a
/// temporary root.
const List<TemporaryCopyRule> temporaryCopyRules = [
  TemporaryCopyRule(
    '^$shareStagingFolder\$',
    writer: 'this app: exports and shared files, one <id>/ per share',
    type: _dir,
    contents: true,
  ),
  TemporaryCopyRule(
    r'^export-.+-\d{8}-\d{4}$',
    writer: 'this app before staging: patient record exports',
    type: _dir,
  ),
  TemporaryCopyRule(
    r'^clinic-export-\d{8}-\d{4}$',
    writer: 'this app before staging: clinic exports',
    type: _dir,
  ),
  TemporaryCopyRule(
    '^$_uuid\$',
    writer:
        'share_plus files shared from memory (<uuid>/<name>), image_picker gallery '
        'copies on Android (<uuid>/<name>), flutter_image_compress scratch '
        'files on Android',
  ),
  TemporaryCopyRule(
    '^$_uuid-?\\d+\\.jpg\$',
    writer: 'image_picker camera shots on Android',
    type: _file,
  ),
  TemporaryCopyRule(
    r'^scaled_.+',
    writer: 'image_picker resized picks on Android',
    type: _file,
  ),
  TemporaryCopyRule(
    r'^image_picker_.+',
    writer: 'image_picker camera shots and gallery picks on iOS (tmp/)',
    type: _file,
  ),
  TemporaryCopyRule(
    r'^share_plus$',
    writer: "share_plus's copy of every shared file on Android",
    type: _dir,
    contents: true,
  ),
  TemporaryCopyRule(
    r'^share$',
    writer: "printing's sharePdf on Android",
    type: _dir,
    contents: true,
  ),
  TemporaryCopyRule(
    r'^[^/]+\.pdf$',
    writer: "printing's sharePdf on iOS (tmp/<name>.pdf)",
    type: _file,
  ),
  TemporaryCopyRule(
    r'^printing-?\d+(\.tmp|pdf)$',
    writer: "printing's raster and print scratch files on Android",
    type: _file,
  ),
];

/// What a sweep did; counts only, because the names carry patient numbers.
@immutable
class TemporarySweepReport {
  /// Creates a report.
  const TemporarySweepReport({
    this.deleted = 0,
    this.waiting = 0,
    this.failed = 0,
  });

  /// Entries deleted.
  final int deleted;

  /// Entries too recent to delete, left for a later launch.
  final int waiting;

  /// Entries that could not be deleted.
  final int failed;
}

/// Deletes the known temporary copies ([rules]) directly inside each of
/// [roots] that nothing has changed for [minAge]. Nothing inside or above a
/// [protect] directory (the store folder) is ever deleted; a missing root is
/// skipped.
Future<TemporarySweepReport> sweepTemporaryCopies({
  required List<Directory> roots,
  List<Directory> protect = const [],
  DateTime Function() clock = DateTime.now,
  Duration minAge = temporaryCopyMinAge,
  List<TemporaryCopyRule> rules = temporaryCopyRules,
}) async {
  final cutoff = clock().subtract(minAge);
  final protected = [for (final d in protect) canonicalPath(d.path)];
  bool isProtected(String path) {
    final p = canonicalPath(path);
    return protected.any(
      (s) => p == s || p.startsWith('$s/') || s.startsWith('$p/'),
    );
  }

  var deleted = 0;
  var waiting = 0;
  var failed = 0;
  Future<void> sweep(FileSystemEntity entry) async {
    if (isProtected(entry.path)) return;
    if ((await _lastChange(entry)).isAfter(cutoff)) {
      waiting++;
    } else if (await deleteQuietly(entry)) {
      deleted++;
    } else {
      failed++;
    }
  }

  for (final root in roots) {
    if (!await root.exists()) continue;
    final List<FileSystemEntity> entries;
    try {
      entries = await root.list(followLinks: false).toList();
    } on FileSystemException catch (e) {
      _log.warning('could not list a temporary root: ${e.osError?.message}');
      continue;
    }
    for (final entry in entries) {
      final name = entryName(entry.path);
      final type = await FileSystemEntity.type(entry.path, followLinks: false);
      final rule = rules.where((r) => r.matches(name, type)).firstOrNull;
      if (rule == null) continue;
      if (!rule.contents) {
        await sweep(entry);
        continue;
      }
      if (isProtected(entry.path)) continue;
      final folder = Directory(entry.path);
      try {
        for (final inner in await folder.list(followLinks: false).toList()) {
          await sweep(inner);
        }
        if (await folder.list().isEmpty) await folder.delete();
      } on FileSystemException catch (e) {
        _log.warning('could not sweep $name/: ${e.osError?.message}');
      }
    }
  }
  return TemporarySweepReport(
    deleted: deleted,
    waiting: waiting,
    failed: failed,
  );
}

/// The newest modification time of [entry] and, for a folder, of anything
/// in it. An entry that cannot be read counts as old.
Future<DateTime> _lastChange(FileSystemEntity entry) async {
  var newest = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void> consider(String path) async {
    final stat = await FileStat.stat(path);
    if (stat.type != FileSystemEntityType.notFound &&
        stat.modified.isAfter(newest)) {
      newest = stat.modified;
    }
  }

  try {
    await consider(entry.path);
    final type = await FileSystemEntity.type(entry.path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await for (final inner in Directory(
        entry.path,
      ).list(recursive: true, followLinks: false)) {
        await consider(inner.path);
      }
    }
  } on FileSystemException {
    // Unreadable: nothing newer to report.
  }
  return newest;
}

/// Sweeps the platform's temporary roots at launch, keeping clear of the
/// [store] folder. Never throws: a failure is logged and the next launch
/// tries again.
Future<void> sweepTemporaryCopiesAtLaunch({required Directory store}) async {
  try {
    final report = await sweepTemporaryCopies(
      roots: await temporaryRoots(),
      protect: [store],
    );
    if (report.deleted + report.waiting + report.failed > 0) {
      _log.info(
        'temporary copies: ${report.deleted} deleted, ${report.waiting} '
        'kept for a later launch, ${report.failed} failed',
      );
    }
  } on Object catch (e, st) {
    _log.error('temporary sweep failed', error: e, stackTrace: st);
  }
}
