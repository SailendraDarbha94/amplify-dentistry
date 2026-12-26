/// Where the app lock is kept on this phone.
///
/// - The settings ([AppLockSettings]) are one row of the device-local
///   `sync_state` table, which never syncs and which the local store wipe
///   leaves alone: the lock belongs to the phone, not to a clinic.
/// - The PIN's check value ([PinSecret]) is in the device vault
///   (`core/device_vault.dart`) under [appLockPinVaultKey], so it never
///   reaches a backup or another phone.
///
/// The database says whether the lock is on; the vault only answers "is this
/// the PIN". A phone whose vault has lost the value (a database copied from
/// another phone, an Android Keystore that dropped its key) therefore stays
/// locked and offers the reset, instead of opening.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:ampdent_mobile/core/session.dart' show AppStateKeys;

import 'app_lock_settings.dart';
import 'pin_code.dart';

/// Vault key of the PIN's check value.
const String appLockPinVaultKey = 'app-lock-pin';

/// Reads and writes the app lock's settings and PIN check value.
class AppLockStore {
  /// Creates the store over the device-local [state] and the [vault].
  const AppLockStore({required this.state, required this.vault});

  /// The `sync_state` table.
  final SyncStateRepository state;

  /// The device vault.
  final DeviceVault vault;

  /// The stored settings; [AppLockSettings.off] when none were stored.
  Future<AppLockSettings> readSettings() async =>
      AppLockSettings.decode(await state.read(AppStateKeys.appLock));

  /// Stores [settings].
  Future<void> writeSettings(AppLockSettings settings) =>
      state.write(AppStateKeys.appLock, settings.encode());

  /// The PIN's check value, or null when the vault holds none it can read.
  /// Throws [DeviceVaultException] when the vault cannot be used right now.
  Future<PinSecret?> readPin() async =>
      PinSecret.decode(await vault.read(appLockPinVaultKey));

  /// Stores the check value of a new PIN, replacing the old one. Throws
  /// [DeviceVaultException] when the vault cannot be used right now.
  Future<void> writePin(PinSecret secret) =>
      vault.write(appLockPinVaultKey, secret.encode());

  /// Removes the check value; a failure is logged, never thrown, because a
  /// value left behind opens nothing once the lock is off.
  Future<void> forgetPin() async {
    try {
      await vault.delete(appLockPinVaultKey);
    } on DeviceVaultException catch (e) {
      const Logger('app-lock').warning('PIN check value not removed: $e');
    }
  }
}

/// The app lock as this launch finds it, read in `main` before the first
/// frame so that a locked app never shows a page first.
///
/// A database created by this launch cannot have a lock, so whatever the
/// vault still holds is from an earlier install (iOS Keychain items outlive
/// the app) and is removed.
Future<AppLockSettings> bootstrapAppLock({
  required AppDatabase db,
  required DeviceVault vault,
  required bool databaseExisted,
}) async {
  final store = AppLockStore(state: DriftSyncStateRepository(db), vault: vault);
  if (!databaseExisted) await store.forgetPin();
  return store.readSettings();
}
