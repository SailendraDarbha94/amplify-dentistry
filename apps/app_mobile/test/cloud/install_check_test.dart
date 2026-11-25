/// The copied-install tripwire (lib/core/install_check.dart): a database is
/// recognised as a copy when its install nonce is not in this phone's vault.
library;

import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:ampdent_mobile/core/install_check.dart';
import 'package:ampdent_mobile/core/local_store_wipe.dart';
import 'package:ampdent_mobile/core/session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/memory_device_vault.dart';

void main() {
  late AppDatabase db;
  late DriftSyncStateRepository syncState;

  setUp(() {
    db = AppDatabase.inMemory(seedOnOpen: false);
    syncState = DriftSyncStateRepository(db);
  });

  tearDown(() => db.close());

  /// One launch on the phone whose vault is [vault]: assess, then stamp
  /// unless nothing changed, as `guardStoredSession` does.
  Future<InstallState> launch(
    DeviceVault vault, {
    bool databaseExisted = true,
  }) async {
    final state = await assessInstall(
      db: db,
      vault: vault,
      databaseExisted: databaseExisted,
    );
    if (state != InstallState.same) await stampInstall(db: db, vault: vault);
    return state;
  }

  Future<String?> recordedNonce() => syncState.read(SyncStateKeys.installNonce);

  test('a new database is fresh and gets one nonce in both places', () async {
    final vault = MemoryDeviceVault({
      installNonceVaultKey: 'left-by-an-old-install',
    });

    expect(await launch(vault, databaseExisted: false), InstallState.fresh);

    final nonce = await recordedNonce();
    expect(nonce, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(vault.values[installNonceVaultKey], nonce);
  });

  test('later launches of the same install change nothing', () async {
    final vault = MemoryDeviceVault();
    await launch(vault, databaseExisted: false);
    final nonce = await recordedNonce();
    final deviceId = await syncState.ensureDeviceId();

    expect(await launch(vault), InstallState.same);
    expect(await launch(vault), InstallState.same);

    expect(await recordedNonce(), nonce);
    expect(await syncState.ensureDeviceId(), deviceId);
  });

  test(
    'a database from a build before the check keeps its device id',
    () async {
      await syncState.write(SyncStateKeys.deviceId, 'device-before');
      final vault = MemoryDeviceVault();

      expect(await launch(vault), InstallState.upgraded);

      expect(await syncState.read(SyncStateKeys.deviceId), 'device-before');
      expect(await recordedNonce(), vault.values[installNonceVaultKey]);
      expect(await launch(vault), InstallState.same);
    },
  );

  group('a database copied onto another phone', () {
    late MemoryDeviceVault oldPhone;

    setUp(() async {
      oldPhone = MemoryDeviceVault();
      await launch(oldPhone, databaseExisted: false);
      await syncState.write(SyncStateKeys.deviceId, 'device-of-the-old-phone');
      await syncState.writeInstant(
        SyncStateKeys.lastHeartbeatAt,
        DateTime.utc(2026, 11, 16),
      );
    });

    test('gets a new device id when the vault has no nonce', () async {
      final newPhone = MemoryDeviceVault();

      expect(await launch(newPhone), InstallState.copied);

      final deviceId = await syncState.read(SyncStateKeys.deviceId);
      expect(deviceId, isNot('device-of-the-old-phone'));
      expect(deviceId, matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(
        await syncState.readInstant(SyncStateKeys.lastHeartbeatAt),
        isNull,
      );
      expect(await recordedNonce(), newPhone.values[installNonceVaultKey]);
      expect(await launch(newPhone), InstallState.same);
    });

    test('gets a new device id when the vault holds another nonce', () async {
      final newPhone = MemoryDeviceVault({installNonceVaultKey: 'its-own'});

      expect(await launch(newPhone), InstallState.copied);
      expect(
        await syncState.read(SyncStateKeys.deviceId),
        isNot('device-of-the-old-phone'),
      );
    });

    test('the session sees the new device id', () async {
      await launch(MemoryDeviceVault());

      final session = await bootstrapSession(db);
      expect(session.deviceId, await syncState.read(SyncStateKeys.deviceId));
      expect(session.deviceId, isNot('device-of-the-old-phone'));
    });

    test('a launch stopped before stamping mints no second id', () async {
      final newPhone = MemoryDeviceVault();
      expect(
        await assessInstall(db: db, vault: newPhone, databaseExisted: true),
        InstallState.copied,
      );
      final firstId = await syncState.read(SyncStateKeys.deviceId);

      expect(await launch(newPhone), InstallState.fresh);
      expect(await syncState.read(SyncStateKeys.deviceId), firstId);
      expect(await launch(newPhone), InstallState.same);
    });
  });

  test(
    'a stamp stopped after the vault write is never taken for a copy',
    () async {
      final vault = MemoryDeviceVault();
      expect(
        await assessInstall(db: db, vault: vault, databaseExisted: false),
        InstallState.fresh,
      );
      // The vault was written, then the launch stopped before the database.
      await vault.write(installNonceVaultKey, 'written-before-the-stop');

      expect(await launch(vault), InstallState.fresh);
      expect(await launch(vault), InstallState.same);
    },
  );

  test('a vault that cannot be read throws and changes nothing', () async {
    final vault = MemoryDeviceVault();
    await launch(vault, databaseExisted: false);
    await syncState.write(SyncStateKeys.deviceId, 'device');
    final nonce = await recordedNonce();
    vault.unavailable = true;

    await expectLater(
      assessInstall(db: db, vault: vault, databaseExisted: true),
      throwsA(isA<DeviceVaultException>()),
    );

    expect(await syncState.read(SyncStateKeys.deviceId), 'device');
    expect(await recordedNonce(), nonce);
    vault.unavailable = false;
    expect(await launch(vault), InstallState.same);
  });

  test('a new database stays fresh until a stamp succeeds', () async {
    final vault = MemoryDeviceVault()..failWrites = true;

    await expectLater(
      launch(vault, databaseExisted: false),
      throwsA(isA<DeviceVaultException>()),
    );
    expect(await recordedNonce(), unstampedInstall);

    vault.failWrites = false;
    expect(await launch(vault), InstallState.fresh);
    expect(await launch(vault), InstallState.same);
  });

  test('wiping the local store to adopt a clinic keeps the install', () async {
    final vault = MemoryDeviceVault();
    await launch(vault, databaseExisted: false);

    await wipeLocalStore(db);

    expect(await launch(vault), InstallState.same);
  });
}
