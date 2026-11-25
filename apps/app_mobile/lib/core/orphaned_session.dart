/// Drops a sign-in session that reached this phone without its clinic data.
///
/// `supabase_flutter` keeps the session in shared preferences, which iOS
/// carries in iCloud and computer backups (NSUserDefaults), while this build
/// leaves the clinic data out of them (README.md, "Phone backups"). A phone
/// restored from such a backup therefore starts with no database and a
/// stored session. Signing that session back in would adopt the clinic with
/// no password and share one refresh token with the old phone, so when the
/// database was not there at launch the stored session is deleted before
/// `Supabase.initialize` reads it, and the user signs in again. Nothing is
/// sent to the server: `signOut` would revoke a session the old phone may
/// still be using. A backup made before this build first ran still holds the
/// database as well; restoring it is not caught here (README.md, "Limits").
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show LocalStorage, SharedPreferencesLocalStorage;

import 'cloud_config.dart';

const Logger _log = Logger('cloud');

/// `supabase_flutter`'s own session store for [config], under the key
/// `Supabase.initialize` uses (`sb-<project ref>-auth-token`).
SharedPreferencesLocalStorage sessionStorageFor(CloudConfig config) =>
    SharedPreferencesLocalStorage(
      persistSessionKey: 'sb-${config.projectRef}-auth-token',
    );

/// Deletes the session held in [storage], if any; returns whether it did.
Future<bool> dropOrphanedSession(LocalStorage storage) async {
  await storage.initialize();
  if (!await storage.hasAccessToken()) return false;
  await storage.removePersistedSession();
  return true;
}

/// Runs [dropOrphanedSession] for a configured project when the database
/// did not exist at launch ([databaseExisted] false). Never throws: a failure
/// is logged and launch carries on. [storage] defaults to
/// [sessionStorageFor] and is injectable for tests.
Future<void> guardRestoredSession(
  CloudConfig config, {
  required bool databaseExisted,
  LocalStorage? storage,
}) async {
  if (!config.isConfigured || databaseExisted) return;
  try {
    if (await dropOrphanedSession(storage ?? sessionStorageFor(config))) {
      _log.warning(
        'removed a sign-in session that arrived without its clinic data',
      );
    }
  } on Object catch (e, st) {
    _log.error(
      'could not check for a restored session',
      error: e,
      stackTrace: st,
    );
  }
}
