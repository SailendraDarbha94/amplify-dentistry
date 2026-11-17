/// Discards everything in the local store so an empty device can adopt a
/// server clinic. Only the device-local `sync_state` rows survive (device
/// id, "continue offline" choice); the clinic link, the acting member and
/// the watermarks there are cleared so the adopt starts clean. The global
/// catalogue and drug master are re-seeded.
///
/// This is the one place the app deletes rows. It is reachable only from
/// the sign-in conflict chooser after a destructive confirmation, for a
/// local clinic that was never linked to the server: `replaceLocalWith`
/// refuses a clinic this phone has linked, whose data may include changes
/// not yet sent and photo, signature and scan files that do not sync.
library;

import 'package:ampdent_data/ampdent_data.dart';

import 'session.dart' show AppStateKeys;

/// Deletes every row of every table except `sync_state`, clears the link
/// and watermarks, and re-seeds the global catalogue.
Future<void> wipeLocalStore(AppDatabase db) async {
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
  for (final key in SyncStateKeys.linkKeys) {
    await syncState.write(key, null);
  }
  await syncState.write(AppStateKeys.activeMemberId, null);
  await syncState.write(SyncStateKeys.lastPushAt, null);
  await syncState.write(SyncStateKeys.lastPullAt, null);
  await syncState.write(SyncStateKeys.lastFullSyncAt, null);
  await syncState.write(SyncStateKeys.roleHoldCheck, null);
  await Seeder(db).seedGlobal();
}
