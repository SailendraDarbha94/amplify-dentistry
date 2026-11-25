/// The copied-install tripwire. Phone backups and transfers leave the
/// database out (README.md, "Phone backups"), but a phone-clone tool that
/// ignores those rules could still copy it. A copy carries the device id,
/// outbox and numbering counters, so two phones would write as one device.
///
/// Each install therefore keeps a random nonce in two places: the database
/// (`sync_state.install_nonce`, which travels with any copy) and the
/// [DeviceVault] under [installNonceVaultKey], which no copy carries (an iOS
/// Keychain item for this device only; an Android Keystore-sealed file in the
/// no-backup folder, which reads as absent on another phone). At launch,
/// before the session is bootstrapped and before Supabase starts, the two
/// are compared: a database whose nonce the vault does not hold is a copy,
/// and gets a new device id; `secureStoredSession` drops its sign-in session
/// (orphaned_session.dart).
///
/// Writes are ordered so that a launch stopped at any point is never taken
/// for a copy on the next one, and a copy never keeps the old device id
/// once [assessInstall] has run.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';

import 'device_vault.dart';

const Logger _log = Logger('install-check');

/// Vault key of this install's nonce.
const String installNonceVaultKey = 'install-nonce';

/// `sync_state.install_nonce` of a database that still needs a nonce: one
/// created this launch, or a copy that has already been given its new device
/// id. Never a UUID, so it never matches the vault.
const String unstampedInstall = 'unstamped';

/// What [assessInstall] found.
enum InstallState {
  /// A database created by this launch, or one whose earlier launches did
  /// not finish stamping it ([unstampedInstall]). Whatever the vault holds
  /// belongs to an earlier install (iOS Keychain items outlive the app).
  fresh,

  /// A database from a build before this check: no nonce yet.
  upgraded,

  /// The database's nonce is the one in this phone's vault.
  same,

  /// The database carries a nonce this phone's vault does not hold: a copy
  /// of another install. [assessInstall] has given it a new device id.
  copied,
}

/// Classifies this launch. On [InstallState.copied] it mints a new device id
/// and, in the same transaction, marks the database [unstampedInstall] and
/// forgets the last heartbeat, so the copy reports itself under the new id
/// and a launch that stops before [stampInstall] starts as
/// [InstallState.fresh] instead of minting yet another id.
///
/// [databaseExisted] is false when the database file was created by this
/// launch (`AppStore.databaseExisted`). Throws [DeviceVaultException] when
/// the vault cannot be read; nothing has changed then, and the caller keeps
/// the cloud off for this launch.
Future<InstallState> assessInstall({
  required AppDatabase db,
  required DeviceVault vault,
  required bool databaseExisted,
  String Function() mintDeviceId = newId,
}) async {
  final syncState = DriftSyncStateRepository(db);
  if (!databaseExisted) {
    // Recorded first, so a vault failure later in this launch cannot lose
    // the fact that this database is new.
    await syncState.write(SyncStateKeys.installNonce, unstampedInstall);
  }
  final recorded = await syncState.read(SyncStateKeys.installNonce);
  if (recorded == unstampedInstall) return InstallState.fresh;
  if (recorded == null || recorded.isEmpty) return InstallState.upgraded;
  final held = await vault.read(installNonceVaultKey);
  if (held == recorded) return InstallState.same;
  await db.transaction(() async {
    await syncState.write(SyncStateKeys.deviceId, mintDeviceId());
    await syncState.write(SyncStateKeys.installNonce, unstampedInstall);
    await syncState.write(SyncStateKeys.lastHeartbeatAt, null);
  });
  _log.warning(
    held == null
        ? 'the database came from another phone or install (no nonce in '
              'this vault); gave it a new device id'
        : 'the database nonce does not match this vault; gave it a new '
              'device id',
  );
  return InstallState.copied;
}

/// Gives this install a new nonce: the vault first, then the database, so a
/// launch that stops in between leaves the database unstamped (or without a
/// nonce) and is stamped again next time, never seen as a copy.
Future<void> stampInstall({
  required AppDatabase db,
  required DeviceVault vault,
  String Function() mintNonce = newId,
}) async {
  final nonce = mintNonce();
  await vault.write(installNonceVaultKey, nonce);
  await DriftSyncStateRepository(db).write(SyncStateKeys.installNonce, nonce);
}
