/// The device vault: short secrets that must never leave this phone. It
/// holds the Supabase session, the PKCE verifier of a sign-in in progress
/// (`device_session_storage.dart`), the install nonce
/// (`install_check.dart`) and the check value of the app lock's PIN, never
/// the PIN (`features/app_lock/app_lock_store.dart`).
///
/// - iOS: Keychain items with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`,
///   never synchronizable (ios/Runner/DeviceVault.swift). iCloud Keychain
///   does not sync them, a backup restores them only onto the same iPhone,
///   and sync can read them while the phone is locked once it has been
///   unlocked since it started. They outlive the app on that phone.
/// - Android: one file per entry in the no-backup folder, AES-256-GCM sealed
///   with a key held in the Android Keystore
///   (android/app/src/main/kotlin/.../DeviceVault.kt). Backup and transfer
///   never copy that folder, and a file copied anyway does not open on
///   another phone, where it reads as absent. Both go with the app.
///
/// Policy: README.md, "Phone backups".
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Channel to the native vault; must equal `DeviceVault.channelName` (iOS)
/// and `DeviceVaultChannel.NAME` (Android).
const MethodChannel deviceVaultChannel = MethodChannel('ampdent/device_vault');

/// A device-bound store of short strings.
abstract class DeviceVault {
  /// The value under [key], or null when there is none.
  Future<String?> read(String key);

  /// Stores [value] under [key], replacing an earlier value.
  Future<void> write(String key, String value);

  /// Removes [key]; succeeds when it is already absent.
  Future<void> delete(String key);
}

/// A vault call that failed; the stored value is unknown and unchanged.
@immutable
class DeviceVaultException implements Exception {
  /// Creates the exception.
  const DeviceVaultException(this.code, [this.message]);

  /// The store cannot be used right now: an iPhone not unlocked since it
  /// started, or an Android Keystore that cannot be reached.
  static const String unavailable = 'unavailable';

  /// No native vault answered (a test without a fake, an unsupported OS).
  static const String missing = 'missing';

  /// [unavailable], [missing], `failed` or `bad-args`.
  final String code;

  /// What went wrong; never a stored value.
  final String? message;

  @override
  String toString() =>
      'DeviceVaultException($code${message == null ? '' : ': $message'})';
}

/// The native vault behind [deviceVaultChannel].
class PlatformDeviceVault implements DeviceVault {
  /// Creates the vault over [channel].
  const PlatformDeviceVault({this.channel = deviceVaultChannel});

  /// The channel to the native vault.
  final MethodChannel channel;

  @override
  Future<String?> read(String key) => _call<String>('read', {'key': key});

  @override
  Future<void> write(String key, String value) =>
      _call<void>('write', {'key': key, 'value': value});

  @override
  Future<void> delete(String key) => _call<void>('delete', {'key': key});

  Future<T?> _call<T>(String method, Map<String, String> arguments) async {
    assert(arguments['key']!.isNotEmpty, 'vault keys are never empty');
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw DeviceVaultException(e.code, e.message);
    } on MissingPluginException catch (e) {
      throw DeviceVaultException(DeviceVaultException.missing, e.message);
    }
  }
}
