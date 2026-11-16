/// In-memory stand-ins for the device vault and for the shared-preferences
/// store builds before the vault used (lib/core/device_vault.dart,
/// lib/core/device_session_storage.dart).
library;

import 'package:ampdent_mobile/core/device_session_storage.dart';
import 'package:ampdent_mobile/core/device_vault.dart';

/// A [DeviceVault] in a map. Set [unavailable] to make every call fail the
/// way a locked iPhone or an unreachable Keystore does, or [failWrites] /
/// [failDeletes] to fail only those calls.
class MemoryDeviceVault implements DeviceVault {
  /// Creates a vault holding [values].
  MemoryDeviceVault([Map<String, String>? values]) : values = {...?values};

  /// What the vault holds.
  final Map<String, String> values;

  /// Every call fails with [DeviceVaultException.unavailable].
  bool unavailable = false;

  /// Writes fail with [DeviceVaultException.unavailable].
  bool failWrites = false;

  /// Deletes fail with [DeviceVaultException.unavailable].
  bool failDeletes = false;

  /// Calls made, as `method key`.
  final List<String> calls = [];

  void _enter(String method, String key, {bool fail = false}) {
    calls.add('$method $key');
    if (unavailable || fail) {
      throw const DeviceVaultException(DeviceVaultException.unavailable);
    }
  }

  @override
  Future<String?> read(String key) async {
    _enter('read', key);
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    _enter('write', key, fail: failWrites);
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _enter('delete', key, fail: failDeletes);
    values.remove(key);
  }
}

/// A [LegacyAuthStore] in a map.
class MemoryLegacyAuthStore implements LegacyAuthStore {
  /// Creates the store holding [values].
  MemoryLegacyAuthStore([Map<String, String>? values]) : values = {...?values};

  /// What shared preferences hold.
  final Map<String, String> values;

  /// Removes fail.
  bool failRemoves = false;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> remove(String key) async {
    if (failRemoves) throw StateError('preferences are read-only');
    values.remove(key);
  }
}
