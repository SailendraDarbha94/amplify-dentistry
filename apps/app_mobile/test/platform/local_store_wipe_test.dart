/// "Discard local data and continue" (`lib/core/local_store_wipe.dart`): the
/// rows go, the discarded clinic's files leave the store folder, and only
/// the store's file folders are ever touched. The store folder is a scratch
/// directory.
library;

import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/cloud_auth.dart' show continueOfflineKey;
import 'package:ampdent_mobile/core/local_store_wipe.dart';
import 'package:ampdent_mobile/features/consent/consent_service.dart';
import 'package:ampdent_mobile/features/dantai/dictation_store.dart';
import 'package:ampdent_mobile/features/dantai/kept_dictation.dart';
import 'package:ampdent_mobile/features/notes/photos/photo_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_env.dart';

void main() {
  late AppTestEnv env;
  late Directory scratch;
  late Directory store;
  late Directory outside;
  final t = DateTime.utc(2026, 11, 2, 9);

  setUp(() async {
    env = await AppTestEnv.open(withPatient: true);
    scratch = await Directory.systemTemp.createTemp('ampdent-wipe-');
    store = Directory('${scratch.path}/store')..createSync();
    outside = Directory('${scratch.path}/outside')..createSync();
  });
  tearDown(() async {
    await env.close();
    await scratch.delete(recursive: true);
  });

  File write(Directory root, String relative) => File('${root.path}/$relative')
    ..createSync(recursive: true)
    ..writeAsStringSync(relative);

  bool has(Directory root, String relative) =>
      FileSystemEntity.typeSync('${root.path}/$relative') !=
      FileSystemEntityType.notFound;

  Future<void> addImage(String id, String filePath) =>
      env.repos.clinical.addImage(
        testCtx,
        ImageRecord(
          id: id,
          clinicId: testClinicId,
          patientId: testPatientId,
          kind: ImageKind.photoIntraoral,
          filePath: filePath,
          capturedAt: t,
          createdAt: t,
        ),
      );

  Future<void> addConsent(String id, String signaturePath) =>
      env.repos.consents.recordConsent(
        testCtx,
        ConsentRecord(
          id: id,
          clinicId: testClinicId,
          patientId: testPatientId,
          templateCode: 'RCT',
          templateVersionHash: 'hash',
          languageCode: 'en',
          renderedText: 'I consent.',
          signerName: 'Asha Rao',
          signerRelation: SignerRelation.self,
          signatureImagePath: signaturePath,
          signedAt: t,
          dentistId: testDentistId,
          dentistRegistrationNumber: 'A-12345',
          deviceId: testDeviceId,
          documentHash: 'doc',
          createdAt: t,
        ),
      );

  Future<void> addLicence(String id, String documentPath) =>
      env.repos.compliance.upsertLicence(
        testCtx,
        Licence(
          id: id,
          clinicId: testClinicId,
          kind: LicenceKind.aerbRegistration,
          identifier: 'AERB-$id',
          documentPath: documentPath,
          createdAt: t,
          updatedAt: t,
        ),
      );

  test("deletes the discarded clinic's files and nothing else", () async {
    const patientDir = 'clinics/$testClinicId/patients/$testPatientId';
    final photo = LocalPhotoStore.relativePath(
      testClinicId,
      testPatientId,
      'img-1',
    );
    final signature = SignatureStore.relativePath(
      testClinicId,
      testPatientId,
      'consent-2',
    );
    write(store, 'ampdent.db.sqlite');
    write(store, photo);
    write(store, signature);
    write(store, 'clinics/$testClinicId/orphan.jpg');
    write(store, 'clinics/clinic-other/patients/p9/images/x.jpg');
    write(store, 'clinics/clinic-remote/patients/p8/images/r.jpg');
    write(store, 'licences/lic-1-1700000000000.jpg');
    write(store, 'licences/lic-unrelated.jpg');
    write(store, 'signatures/consent-1.png');
    write(store, 'signatures/consent-unrelated.png');
    final elsewhere = write(outside, 'iopa.png');
    // Dictations waiting for approval, one in each of two clinics.
    final dictations = FileDictationStore(() async => store);
    for (final clinicId in [testClinicId, 'clinic-other']) {
      await dictations.write(
        clinicId,
        KeptDictation(
          patientId: testPatientId,
          sessionId: 'session-1',
          sequence: 1,
          dictatedAt: t,
          transcript: const ['pain lower left three days'],
        ),
      );
    }

    await addImage('img-1', photo);
    // An absolute path from a build before the store folder, re-rooted by
    // its clinics/ tail, and one that still points outside the store.
    await addImage(
      'img-2',
      '/old/container/Documents/$patientDir/images/img-2.jpg',
    );
    await addImage('img-3', elsewhere.path);
    // A row of the discarded clinic pointing into the adopted one.
    await addImage('img-4', 'clinics/clinic-remote/patients/p8/images/r.jpg');
    await addConsent(
      'consent-1',
      '/old/container/Documents/signatures/consent-1.png',
    );
    await addConsent('consent-2', signature);
    await addLicence('lic-1', 'licences/lic-1-1700000000000.jpg');
    // A path that resolves outside the file folders, onto the database.
    await addLicence('lic-2', 'licences/../ampdent.db.sqlite');

    await wipeLocalStore(
      env.db,
      storeDirectory: () async => store,
      keepClinicId: 'clinic-remote',
    );

    expect(has(store, 'clinics/$testClinicId'), isFalse);
    expect(await dictations.all(testClinicId), isEmpty);
    expect(await dictations.all('clinic-other'), hasLength(1));
    expect(has(store, 'licences/lic-1-1700000000000.jpg'), isFalse);
    expect(has(store, 'signatures/consent-1.png'), isFalse);

    expect(has(store, 'ampdent.db.sqlite'), isTrue, reason: 'the database');
    expect(has(store, 'clinics/clinic-other/patients/p9/images/x.jpg'), isTrue);
    expect(
      has(store, 'clinics/clinic-remote/patients/p8/images/r.jpg'),
      isTrue,
    );
    expect(has(store, 'licences/lic-unrelated.jpg'), isTrue);
    expect(has(store, 'signatures/consent-unrelated.png'), isTrue);
    expect(elsewhere.existsSync(), isTrue, reason: 'outside the store');

    expect(await env.repos.clinics.getClinic(testClinicId), isNull);
    expect(await env.repos.clinical.imagesForPatient(testPatientId), isEmpty);
  });

  test(
    'clears the previous clinic from sync_state and keeps its rows',
    () async {
      final syncState = DriftSyncStateRepository(env.db);
      await syncState.write(SyncStateKeys.deviceId, testDeviceId);
      await syncState.write(continueOfflineKey, '1');
      await syncState.write(SyncStateKeys.linkedClinicId, testClinicId);
      await syncState.writeInstant(SyncStateKeys.lastHeartbeatAt, t);
      await syncState.writeInstant(SyncStateKeys.lastPushAt, t);
      final rejected = SyncStateKeys.rejected('patients', testPatientId);
      await syncState.write(rejected, '{"error":"rejected","statusCode":409}');
      await syncState.setWatermark(
        'patients',
        const SyncWatermark('2026-11-02T09:00:00.000000Z', lastKey: 'p1'),
      );
      Future<Set<String>> keys() async => {
        for (final row
            in await env.db
                .customSelect('SELECT state_key FROM sync_state')
                .get())
          row.read<String>('state_key'),
      };
      final before = await keys();

      await wipeLocalStore(env.db, storeDirectory: () async => store);

      expect(await syncState.read(SyncStateKeys.deviceId), testDeviceId);
      expect(await syncState.read(continueOfflineKey), '1');
      expect(await syncState.linkedClinicId(), isNull);
      expect(await syncState.read(SyncStateKeys.lastHeartbeatAt), isNull);
      expect(await syncState.read(SyncStateKeys.lastPushAt), isNull);
      expect(await syncState.read(rejected), isNull);
      expect(await syncState.rejectedNotes(), isEmpty);
      expect(await syncState.watermark('patients'), isNull);
      expect(
        await keys(),
        containsAll(before),
        reason: 'values cleared, rows kept',
      );
    },
  );

  test('a store folder that cannot be found leaves the files and still '
      'wipes the rows', () async {
    write(store, 'clinics/$testClinicId/orphan.jpg');

    await wipeLocalStore(
      env.db,
      storeDirectory: () async => throw const FileSystemException('gone'),
    );

    expect(await env.repos.clinics.getClinic(testClinicId), isNull);
    expect(has(store, 'clinics/$testClinicId/orphan.jpg'), isTrue);
  });
}
