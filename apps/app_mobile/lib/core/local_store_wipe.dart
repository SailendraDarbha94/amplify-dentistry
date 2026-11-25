/// Discards everything in the local store so an empty device can adopt a
/// server clinic. Only the device-local `sync_state` rows survive (device
/// id, "continue offline" choice); the clinic link, the acting member,
/// watermarks, heartbeat time and rejected-row notes there are cleared, the
/// rows staying with no value, so the adopt starts clean. The global
/// catalogue and drug master are re-seeded. Then the discarded clinic's
/// files leave the store folder (`app_store.dart`): `clinics/<clinicId>/`
/// (photos and signatures) and every licence scan, photo or signature a
/// discarded row pointed to there.
///
/// This is the one place the app deletes rows. It is reachable only from
/// the sign-in conflict chooser after a destructive confirmation, for a
/// local clinic that was never linked to the server: `replaceLocalWith`
/// refuses a clinic this phone has linked, whose data may include changes
/// not yet sent and photo, signature and scan files that do not sync.
/// Files go only after the rows are gone, so a failed wipe never leaves a
/// row pointing at a missing file, and nothing outside the store's file
/// folders ([appStoreFileFolders]) is touched, the database least of all.
library;

import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';

import 'app_store.dart';
import 'session.dart' show AppStateKeys;
import 'stored_file_path.dart';
import 'temp_files.dart';

const Logger _log = Logger('local-store-wipe');

/// Deletes every row of every table except `sync_state`, clears the link,
/// the acting member, watermarks, heartbeat and rejected-row notes,
/// re-seeds the global catalogue, and deletes the discarded clinic's files
/// under [storeDirectory]. The folder of [keepClinicId] (the clinic about to
/// be adopted) is kept even if a discarded row pointed into it.
Future<void> wipeLocalStore(
  AppDatabase db, {
  Future<Directory> Function() storeDirectory = appStoreDirectory,
  String? keepClinicId,
}) async {
  final files = await _DiscardedFiles.read(db);
  await db.customStatement('PRAGMA foreign_keys = OFF');
  try {
    await db.transaction(() async {
      for (final table in db.allTables) {
        final name = table.actualTableName;
        if (name == 'sync_state') continue;
        await db.customUpdate('DELETE FROM "$name"', updates: {table});
      }
    });
  } finally {
    await db.customStatement('PRAGMA foreign_keys = ON');
  }
  final syncState = DriftSyncStateRepository(db);
  await syncState.resetWatermarks();
  for (final key in [
    ...SyncStateKeys.linkKeys,
    AppStateKeys.activeMemberId,
    SyncStateKeys.lastPushAt,
    SyncStateKeys.lastPullAt,
    SyncStateKeys.lastFullSyncAt,
    SyncStateKeys.lastHeartbeatAt,
    SyncStateKeys.roleHoldCheck,
    ...(await syncState.rejectedNotes()).keys,
  ]) {
    await syncState.write(key, null);
  }
  await Seeder(db).seedGlobal();
  await files.delete(storeDirectory, keepClinicId: keepClinicId);
}

/// The file references of the rows about to be discarded, read before they
/// go.
class _DiscardedFiles {
  _DiscardedFiles(this.clinicIds, this.references);

  /// Clinics whose `clinics/<id>/` folder goes.
  final List<String> clinicIds;

  /// Stored paths with the store folder each re-roots under
  /// ([resolveStoredFile]): licence scans, photos and signatures.
  final List<(String path, String folder)> references;

  static Future<_DiscardedFiles> read(AppDatabase db) async {
    Future<List<String>> column(String table, String column) async {
      final rows = await db
          .customSelect(
            'SELECT "$column" AS p FROM "$table" WHERE "$column" IS NOT NULL',
          )
          .get();
      return [for (final row in rows) row.read<String>('p')];
    }

    final images = db.imageRecords.actualTableName;
    return _DiscardedFiles(
      await column(db.clinics.actualTableName, db.clinics.id.name),
      [
        for (final p in await column(
          db.licences.actualTableName,
          db.licences.documentPath.name,
        ))
          (p, 'licences'),
        for (final p in await column(
          db.consentRecords.actualTableName,
          db.consentRecords.signatureImagePath.name,
        ))
          (p, 'signatures'),
        for (final p in await column(images, db.imageRecords.filePath.name))
          (p, 'clinics'),
        for (final p in await column(
          images,
          db.imageRecords.thumbnailPath.name,
        ))
          (p, 'clinics'),
      ],
    );
  }

  /// Deletes the clinic folders and referenced files under the store
  /// folder. Failures are logged, never thrown: the rows are already gone.
  Future<void> delete(
    Future<Directory> Function() storeDirectory, {
    String? keepClinicId,
  }) async {
    if (clinicIds.isEmpty && references.isEmpty) return;
    final Directory store;
    try {
      store = await storeDirectory();
    } on Object catch (e) {
      _log.error('no store folder; the discarded files stay', error: e);
      return;
    }
    final folders = [
      for (final name in appStoreFileFolders) Directory('${store.path}/$name'),
    ];
    final kept = keepClinicId == null
        ? null
        : Directory('${store.path}/clinics/$keepClinicId');
    final targets = <FileSystemEntity>[
      for (final id in clinicIds)
        if (id != keepClinicId) Directory('${store.path}/clinics/$id'),
      for (final (path, folder) in references)
        await resolveStoredFile(path, root: () async => store, folder: folder),
    ];
    var skipped = 0;
    var failed = 0;
    for (final target in targets) {
      final inStore = folders.any((f) => isInside(target.path, f));
      final inKept =
          kept != null &&
          (samePath(target.path, kept.path) || isInside(target.path, kept));
      if (!inStore || inKept) {
        skipped++;
      } else if (!await deleteQuietly(target)) {
        failed++;
      }
    }
    _log.info(
      "deleted the discarded clinic's files ($failed failed, $skipped left: "
      'outside the store folder or the adopted clinic)',
    );
  }
}
