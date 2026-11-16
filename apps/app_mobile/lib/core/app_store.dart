/// The one folder on the phone that holds every clinic file: the database,
/// clinical photos, consent signatures and licence scans.
///
/// It is `<application support>/ampdent`: `Library/Application Support/
/// ampdent` on iOS, `files/ampdent` on Android. iOS marks the folder excluded
/// from iCloud and computer backups at launch, before the engine starts
/// (`BackupExclusion` in ios/Runner/AppDelegate.swift, which uses the same
/// [appStoreFolder] and also flags an older build's files still in
/// Documents); Android's backup rules exclude every storage domain
/// (android/app/src/main/res/xml). Builds before this folder existed kept the
/// same files directly in the documents directory, and [openAppStore] moves
/// them in on the first launch. Policy and consequences: README.md, "Phone
/// backups".
library;

import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// The store folder's name inside the application-support directory.
const String appStoreFolder = 'ampdent';

/// Name of the clinic database; [AppDatabase.fileName] gives its file.
const String databaseName = 'ampdent.db';

/// Folders the file stores keep under the store root. `signatures/` is where
/// builds before the `clinics/<id>/patients/<id>/signatures/` layout wrote.
const List<String> appStoreFileFolders = ['clinics', 'licences', 'signatures'];

/// Moves a file or directory to [newPath]; injectable for tests.
typedef StoreMove = Future<void> Function(
  FileSystemEntity entity,
  String newPath,
);

Future<void> _rename(FileSystemEntity entity, String newPath) =>
    entity.rename(newPath);

const Logger _log = Logger('app-store');

/// Where this launch keeps its data.
@immutable
class AppStore {
  /// Creates the result.
  const AppStore({
    required this.directory,
    required this.databaseExisted,
    this.leftBehind = const [],
  });

  /// The folder every store resolves against: the store folder, or for this
  /// launch only the documents directory, when an older build's database had
  /// to stay there (see [openAppStore]).
  final Directory directory;

  /// Whether the database file was there before this launch opened it. It is
  /// false on a fresh install and on a phone restored from a backup taken
  /// after this build ran, which carries no clinic data. A backup taken
  /// before still holds the database in Documents, so restoring it brings the
  /// old phone's copy back and this is true.
  final bool databaseExisted;

  /// Entries an older build left in the documents directory that stayed
  /// there this launch. They are tried again on the next launch; when the
  /// documents directory holds a second database, it and its folders stay
  /// until someone looks at them.
  final List<String> leftBehind;
}

/// Creates the store folder under [support], moves what an older build left
/// in [legacy] (the documents directory) into it, and reports whether the
/// database was already there. A file-system problem is logged and the launch
/// uses the documents directory instead, so the clinic never opens onto an
/// empty database while its data sits elsewhere; it throws only when neither
/// directory can be used.
///
/// Moves are renames inside the app's own container, and nothing is ever
/// overwritten.
/// - The database moves alone. If a crash left a non-empty journal next to
///   it, this launch opens it where it is (SQLite rolls the journal back and
///   deletes it on open) and the next launch moves it, so a database is
///   never separated from its hot journal.
/// - Each file folder moves whole when the store does not have it yet, and
///   file by file when it does (a failed move earlier, then a new photo).
/// - A second database in [legacy] while the store has one (an older build
///   installed over this one) is left in place with its folders.
Future<AppStore> openAppStore({
  required Future<Directory> Function() support,
  required Future<Directory> Function() legacy,
  StoreMove move = _rename,
}) async {
  final dbFile = AppDatabase.fileName(databaseName);
  Directory? old;
  try {
    old = await legacy();
  } on Object catch (e) {
    _log.error('no documents directory; nothing to move', error: e);
  }
  final Directory root;
  try {
    root = Directory('${(await support()).path}/$appStoreFolder');
    await root.create(recursive: true);
  } on Object catch (e) {
    if (old == null) rethrow;
    _log.error(
      'could not create the store folder; using the documents directory '
      'for this launch',
      error: e,
    );
    final existed = await File('${old.path}/$dbFile').exists();
    return AppStore(
      directory: old,
      databaseExisted: existed,
      leftBehind: existed ? [dbFile] : const [],
    );
  }
  final storeDatabase = File('${root.path}/$dbFile');
  if (old == null) {
    return AppStore(
      directory: root,
      databaseExisted: await storeDatabase.exists(),
    );
  }

  final leftBehind = <String>[];
  final database = File('${old.path}/$dbFile');
  if (await database.exists()) {
    if (await storeDatabase.exists()) {
      _log.warning(
        'the documents directory holds a second database; leaving it and its '
        'folders in place',
      );
      leftBehind.add(dbFile);
      for (final name in appStoreFileFolders) {
        if (await Directory('${old.path}/$name').exists()) leftBehind.add(name);
      }
      return AppStore(
        directory: root,
        databaseExisted: true,
        leftBehind: leftBehind,
      );
    }
    final journal = File('${old.path}/$dbFile-journal');
    if (await journal.exists()) {
      if (await journal.length() > 0) {
        _log.warning(
          'the old database has a journal from an interrupted write; opening '
          'it in place this launch and moving it on the next',
        );
        return AppStore(
          directory: old,
          databaseExisted: true,
          leftBehind: [dbFile],
        );
      }
      // An empty journal is not hot: nothing to roll back.
      try {
        await journal.delete();
      } on FileSystemException catch (e) {
        _log.warning('could not delete an empty journal', error: e);
      }
    }
    try {
      await move(database, storeDatabase.path);
    } on FileSystemException catch (e) {
      _log.error(
        'could not move the database into the store; using the documents '
        'directory for this launch',
        error: e,
      );
      return AppStore(
        directory: old,
        databaseExisted: true,
        leftBehind: [dbFile],
      );
    }
  }

  for (final name in appStoreFileFolders) {
    final source = Directory('${old.path}/$name');
    if (!await source.exists()) continue;
    final target = Directory('${root.path}/$name');
    if (!await target.exists()) {
      try {
        await move(source, target.path);
        continue;
      } on FileSystemException catch (e) {
        _log.error('could not move $name/ into the store', error: e);
        leftBehind.add(name);
        continue;
      }
    }
    if (!await _merge(source, target, move)) {
      _log.warning('some files in $name/ are in both places; left in place');
      leftBehind.add(name);
    }
  }

  return AppStore(
    directory: root,
    databaseExisted: await storeDatabase.exists(),
    leftBehind: leftBehind,
  );
}

/// Moves every file under [source] to the same relative path under [target]
/// unless one is already there, then removes the folders it emptied. Returns
/// whether nothing was left behind.
Future<bool> _merge(Directory source, Directory target, StoreMove move) async {
  var complete = true;
  final entries = await source
      .list(recursive: true, followLinks: false)
      .toList();
  for (final file in entries.whereType<File>()) {
    final relative = file.path.substring(source.path.length + 1);
    final destination = File('${target.path}/$relative');
    if (await destination.exists()) {
      complete = false;
      continue;
    }
    try {
      await destination.parent.create(recursive: true);
      await move(file, destination.path);
    } on FileSystemException catch (e) {
      _log.error('could not move $relative into the store', error: e);
      complete = false;
    }
  }
  final folders = [...entries.whereType<Directory>(), source]
    ..sort((a, b) => b.path.length.compareTo(a.path.length));
  for (final folder in folders) {
    try {
      if (await folder.list().isEmpty) await folder.delete();
    } on FileSystemException {
      // Still in use or not empty: it stays, and so do its files.
    }
  }
  return complete;
}

Future<AppStore>? _store;

/// The store for this process, opened once by [openAppStore] with the
/// platform directories. `main` awaits it before the database opens; the
/// file stores reach the same folder through [appStoreDirectory].
Future<AppStore> resolveAppStore() => _store ??= openAppStore(
  support: getApplicationSupportDirectory,
  legacy: getApplicationDocumentsDirectory,
);

/// The store folder: the root of the database and of every file store on
/// the device.
Future<Directory> appStoreDirectory() async =>
    (await resolveAppStore()).directory;
