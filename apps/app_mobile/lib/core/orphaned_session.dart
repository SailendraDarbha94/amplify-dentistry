/// Keeps a stored sign-in session from outliving the database it belongs
/// to, and from riding along with a database copied onto another phone.
///
/// The session lives in the device vault (device_session_storage.dart),
/// which never reaches another phone. On iOS, though, Keychain items outlive
/// the app: deleting and reinstalling it, or restoring this iPhone from its
/// own backup, brings back the session while the database stays gone
/// (backups leave it out, README.md, "Phone backups"). Builds before the
/// vault kept the session in shared preferences, which iOS backups carry to
/// any phone. Signing such a session back in would adopt the clinic with no
/// password and share one refresh token with the phone that still uses it.
///
/// So at launch, before `bootstrapSession` and `Supabase.initialize`,
/// [guardStoredSession] runs the install check (install_check.dart) and:
/// - on a fresh database or a copied one deletes the stored session, without
///   telling the server (gotrue's `signOut` calls `/logout`, which would
///   revoke a session the other phone may still be using);
/// - otherwise moves a session an earlier build left in shared preferences
///   into the vault, once, and deletes it there.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';

import 'cloud_config.dart';
import 'device_session_storage.dart';
import 'device_vault.dart';
import 'install_check.dart';

const Logger _log = Logger('cloud');

/// Deletes the session and the PKCE verifier stored under [sessionKey] from
/// [vault] and from [legacy] without any request to the server. Returns
/// whether anything was there.
Future<bool> dropStoredSession({
  required DeviceVault vault,
  required LegacyAuthStore legacy,
  required String sessionKey,
}) async {
  var found = false;
  for (final key in authKeys(sessionKey)) {
    if (await vault.read(key) != null) {
      await vault.delete(key);
      found = true;
    }
    if (await legacy.read(key) != null) {
      await legacy.remove(key);
      found = true;
    }
  }
  return found;
}

/// Checks this install and secures the stored session before anything reads
/// it (see the library comment). Returns whether Supabase may start this
/// launch: false for an offline-only build, and false whenever a step fails,
/// so neither a copied session nor a copied device id reaches the server;
/// every step runs again on the next launch. Never throws.
///
/// [databaseExisted] comes from `AppStore.databaseExisted`; [legacy]
/// defaults to [SharedPreferencesAuthStore] and is injectable for tests.
Future<bool> guardStoredSession({
  required AppDatabase db,
  required DeviceVault vault,
  required CloudConfig config,
  required bool databaseExisted,
  LegacyAuthStore? legacy,
}) async {
  final InstallState state;
  try {
    state = await assessInstall(
      db: db,
      vault: vault,
      databaseExisted: databaseExisted,
    );
  } on Object catch (e, st) {
    _log.error(
      'could not check this install; cloud sync stays off this launch',
      error: e,
      stackTrace: st,
    );
    return false;
  }
  try {
    if (config.isConfigured) {
      final store = legacy ?? SharedPreferencesAuthStore();
      final sessionKey = sessionKeyFor(config);
      switch (state) {
        case InstallState.fresh:
        case InstallState.copied:
          final dropped = await dropStoredSession(
            vault: vault,
            legacy: store,
            sessionKey: sessionKey,
          );
          if (dropped) {
            _log.warning(
              state == InstallState.fresh
                  ? 'removed a sign-in session left from before this '
                        'database existed'
                  : 'removed the sign-in session of the install this '
                        'database was copied from',
            );
          }
        case InstallState.upgraded:
        case InstallState.same:
          final moved = await moveLegacySession(
            legacy: store,
            vault: vault,
            sessionKey: sessionKey,
          );
          if (moved > 0) {
            _log.info('moved the sign-in session out of shared preferences');
          }
      }
    }
    if (state != InstallState.same) await stampInstall(db: db, vault: vault);
    return config.isConfigured;
  } on Object catch (e, st) {
    _log.error(
      'could not secure the stored session ($state); cloud sync stays off '
      'this launch',
      error: e,
      stackTrace: st,
    );
    return false;
  }
}
