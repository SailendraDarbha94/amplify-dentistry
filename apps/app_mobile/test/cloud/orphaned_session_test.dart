/// The launch guard (lib/core/orphaned_session.dart): a stored session that
/// outlived its database, or came with a copied one, is deleted before
/// Supabase starts; otherwise a session left in shared preferences moves
/// into the device vault (README.md, "Phone backups").
library;

import 'dart:io';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/cloud_config.dart';
import 'package:ampdent_mobile/core/device_session_storage.dart';
import 'package:ampdent_mobile/core/install_check.dart';
import 'package:ampdent_mobile/core/orphaned_session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/memory_device_vault.dart';

void main() {
  const configured = CloudConfig(
    url: 'https://abcdefgh.supabase.co',
    anonKey: 'anon',
  );
  const sessionKey = 'sb-abcdefgh-auth-token';
  const sessionJson = '{"access_token":"a","refresh_token":"r"}';

  late AppDatabase db;
  late DriftSyncStateRepository syncState;
  late MemoryDeviceVault vault;
  late MemoryLegacyAuthStore legacy;

  setUp(() {
    db = AppDatabase.inMemory(seedOnOpen: false);
    syncState = DriftSyncStateRepository(db);
    vault = MemoryDeviceVault();
    legacy = MemoryLegacyAuthStore();
  });

  tearDown(() => db.close());

  Future<bool> launch({
    bool databaseExisted = true,
    CloudConfig config = configured,
  }) => guardStoredSession(
    db: db,
    vault: vault,
    config: config,
    databaseExisted: databaseExisted,
    legacy: legacy,
  );

  /// The vault without the install nonce.
  Map<String, String> vaultSecrets() =>
      {...vault.values}..remove(installNonceVaultKey);

  test('a session that outlived its database is deleted, with no request to '
      'the server', () async {
    // Keychain items left by an earlier install of the app, and a session
    // restored into shared preferences from an older backup.
    vault.values.addAll({sessionKey: sessionJson, pkceVerifierKey: 'v'});
    legacy.values.addAll({sessionKey: sessionJson, pkceVerifierKey: 'v'});

    final allowed = await HttpOverrides.runZoned(
      () => launch(databaseExisted: false),
      createHttpClient: (_) => throw StateError('the guard used the network'),
    );

    expect(allowed, isTrue);
    expect(vaultSecrets(), isEmpty);
    expect(legacy.values, isEmpty);
    expect(vault.values[installNonceVaultKey], isNotNull);
  });

  test('a session signed in after a fresh start is kept', () async {
    expect(await launch(databaseExisted: false), isTrue);
    await vault.write(sessionKey, sessionJson);

    expect(await launch(), isTrue);
    expect(await launch(), isTrue);

    expect(vault.values[sessionKey], sessionJson);
  });

  test(
    'a copied database loses the session and the device id it came with',
    () async {
      // The old phone's install, then its database and shared preferences
      // copied onto a phone whose vault has nothing.
      expect(await launch(databaseExisted: false), isTrue);
      await syncState.write(SyncStateKeys.deviceId, 'device-of-the-old-phone');
      vault = MemoryDeviceVault();
      legacy.values[sessionKey] = sessionJson;

      expect(await launch(), isTrue);

      expect(legacy.values, isEmpty);
      expect(vaultSecrets(), isEmpty);
      expect(
        await syncState.read(SyncStateKeys.deviceId),
        isNot('device-of-the-old-phone'),
      );
    },
  );

  test('an upgraded install moves its session into the vault, once', () async {
    await syncState.write(SyncStateKeys.deviceId, 'device');
    legacy.values.addAll({sessionKey: sessionJson, pkceVerifierKey: 'v'});

    expect(await launch(), isTrue);

    expect(vaultSecrets(), {sessionKey: sessionJson, pkceVerifierKey: 'v'});
    expect(legacy.values, isEmpty);
    expect(await syncState.read(SyncStateKeys.deviceId), 'device');

    vault.calls.clear();
    expect(await launch(), isTrue);
    expect(vault.calls.where((c) => !c.startsWith('read')), isEmpty);
  });

  test('the same install moves a leftover in shared preferences', () async {
    expect(await launch(databaseExisted: false), isTrue);
    legacy.values[sessionKey] = sessionJson;

    expect(await launch(), isTrue);

    expect(vault.values[sessionKey], sessionJson);
    expect(legacy.values, isEmpty);
  });

  test(
    'an offline-only build checks the install and leaves sessions alone',
    () async {
      expect(
        await launch(databaseExisted: false, config: const CloudConfig()),
        isFalse,
      );
      await syncState.write(SyncStateKeys.deviceId, 'device-of-the-old-phone');
      vault = MemoryDeviceVault();
      legacy.values[sessionKey] = sessionJson;

      expect(await launch(config: const CloudConfig()), isFalse);

      expect(
        await syncState.read(SyncStateKeys.deviceId),
        isNot('device-of-the-old-phone'),
      );
      expect(legacy.values, {sessionKey: sessionJson});
    },
  );

  test(
    'a vault that cannot be read keeps the cloud off and changes nothing',
    () async {
      expect(await launch(databaseExisted: false), isTrue);
      await syncState.write(SyncStateKeys.deviceId, 'device');
      await vault.write(sessionKey, sessionJson);
      vault.unavailable = true;

      expect(await launch(), isFalse);

      vault.unavailable = false;
      expect(vault.values[sessionKey], sessionJson);
      expect(await syncState.read(SyncStateKeys.deviceId), 'device');
      expect(await launch(), isTrue);
    },
  );

  test('a delete that fails keeps the cloud off and is retried', () async {
    vault.values[sessionKey] = sessionJson;
    vault.failDeletes = true;

    expect(await launch(databaseExisted: false), isFalse);
    expect(await syncState.read(SyncStateKeys.installNonce), unstampedInstall);

    vault.failDeletes = false;
    expect(await launch(), isTrue);
    expect(vaultSecrets(), isEmpty);
  });

  test(
    'a move that fails keeps the cloud off and the session where it was',
    () async {
      legacy.values[sessionKey] = sessionJson;
      vault.failWrites = true;

      expect(await launch(), isFalse);

      expect(legacy.values, {sessionKey: sessionJson});
      vault.failWrites = false;
      expect(await launch(), isTrue);
      expect(vault.values[sessionKey], sessionJson);
    },
  );
}
