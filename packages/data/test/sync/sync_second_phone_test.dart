import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase/supabase.dart';

import 'sync_helpers.dart';

/// Phones of one clinic against one server: phone A created the clinic
/// ([ctx], device code DEVI) and pushes; other phones adopt it with a full
/// pull and add patients (README.md, "Numbering" and "Linking a device").
/// The fake enforces `patients_clinic_patient_number_uniq`.
///
/// The fakes stamp server rows from their own clock, which runs behind the
/// real time local settings rows carry, so a pulled setting never replaces
/// a local one here: checks of who is primary read the server's rows.
void main() {
  const phoneB = ActorContext(
    clinicId: clinicId,
    actorId: dentistId,
    deviceId: '7f3a9c2e-0000-4000-8000-000000000002',
  );
  // Shares phone B's device code (7F3A): one chance in 65,536 per pair.
  const phoneC = ActorContext(
    clinicId: clinicId,
    actorId: dentistId,
    deviceId: '7f3a0000-0000-4000-8000-000000000003',
  );
  const primaryKey = '$clinicId:${SettingKeys.primaryDeviceId}';

  late SyncTestEnv a;

  setUp(() async {
    a = await SyncTestEnv.open(withPatient: false);
    await a.state.write(SyncStateKeys.deviceId, deviceId);
    a.fake.uniqueIndexes['patients'] = [
      ['clinic_id', 'patient_number'],
    ];
  });
  tearDown(() => a.close());

  Future<List<String>> addPatients(
    DriftRepositories repos,
    ActorContext actor,
    String idPrefix,
    int count,
  ) async {
    final numbers = <String>[];
    for (var i = 1; i <= count; i++) {
      final number = await repos.clinics.nextPatientNumber(actor);
      await repos.patients.upsert(
        actor,
        patient(id: '$idPrefix-$i', number: number),
      );
      numbers.add(number);
    }
    return numbers;
  }

  /// Pushes and expects every row accepted: nothing quarantined or held.
  Future<void> push(SupabaseSyncEngine engine, OutboxRepository outbox) async {
    await engine.pushPending();
    expect(
      engine.current.status,
      SyncStatus.idle,
      reason: engine.current.error,
    );
    expect(engine.lastPushReport!.rowsQuarantined, 0);
    expect(await outbox.heldCount(clinicId), 0);
  }

  Set<String> serverNumbers() => {
    for (final r in a.fake.rows('patients')) '${r['patient_number']}',
  };

  /// The server's `device.primary` value, or null when it has none.
  String? serverPrimary() {
    for (final r in a.fake.rows('settings')) {
      if (r['setting_key'] == SettingKeys.primaryDeviceId) {
        return '${r['value_json']}';
      }
    }
    return null;
  }

  test('the adopting phone keeps the creator as primary and numbers clear '
      'of it, offline on both phones', () async {
    expect(await addPatients(a.repos, ctx, 'pa', 3), [
      'P-00001',
      'P-00002',
      'P-00003',
    ]);
    final engineA = a.engine();
    await push(engineA, a.repos.outbox);
    expect(serverPrimary(), contains(deviceId));

    final b = await _Phone.adopt(a, phoneB.deviceId);
    addTearDown(b.close);
    expect(await b.repos.clinics.primaryDeviceId(clinicId), deviceId);
    expect(await b.repos.patients.watchCount(clinicId).first, 3);

    // Both phones add patients before either syncs again.
    expect(await addPatients(b.repos, phoneB, 'pb', 2), [
      'P-7F3A-00001',
      'P-7F3A-00002',
    ]);
    expect(await addPatients(a.repos, ctx, 'pa-off', 2), [
      'P-00004',
      'P-00005',
    ]);
    await push(b.engine(), b.repos.outbox);
    await push(engineA, a.repos.outbox);
    expect(serverNumbers(), hasLength(7));
    // Phone B never wrote the primary setting, here or on the server.
    expect(
      await b.repos.audit.forEntity(clinicId, 'Setting', primaryKey),
      isEmpty,
    );
    expect(serverPrimary(), contains(deviceId));

    await engineA.pullSince(null);
    expect(await a.repos.clinics.primaryDeviceId(clinicId), deviceId);
    expect(await a.repos.clinics.nextPatientNumber(ctx), 'P-00006');
  });

  test(
    'with the primary setting not on the server, the adopting phone '
    'does not claim it; the creator publishes it after its next pull',
    () async {
      // Phone A as a Stage F-H build left it: the defaults only seeded.
      await asStageFHClinic(a.env);
      await addPatients(a.repos, ctx, 'pa', 3);
      final engineA = a.engine();
      await push(engineA, a.repos.outbox);
      expect(serverPrimary(), isNull);

      final b = await _Phone.adopt(a, phoneB.deviceId);
      addTearDown(b.close);
      expect(await b.repos.clinics.primaryDeviceId(clinicId), isNull);
      expect(await addPatients(b.repos, phoneB, 'pb', 1), ['P-7F3A-00001']);
      expect(await b.repos.clinics.primaryDeviceId(clinicId), isNull);
      final engineB = b.engine();
      await push(engineB, b.repos.outbox);
      expect(serverPrimary(), isNull);

      // The upgraded creator: a sync pulls first, then queues the seeded
      // primary (only that setting), which the next push sends.
      await engineA.syncNow();
      expect(
        [
          for (final o in await a.repos.outbox.pending(clinicId))
            if (o.targetTable == 'settings') o.rowId,
        ],
        [primaryKey],
      );
      await push(engineA, a.repos.outbox);
      expect(serverPrimary(), contains(deviceId));

      await engineB.pullSince(null);
      expect(await b.repos.clinics.primaryDeviceId(clinicId), deviceId);
      expect(await addPatients(b.repos, phoneB, 'pb-2', 1), ['P-7F3A-00002']);
      expect(await addPatients(a.repos, ctx, 'pa-2', 1), ['P-00004']);
      await push(engineB, b.repos.outbox);
      await push(engineA, a.repos.outbox);
      expect(serverNumbers(), hasLength(6));
    },
  );

  test('a phone that discarded its data and adopts again continues its own '
      'coded sequence', () async {
    await addPatients(a.repos, ctx, 'pa', 1);
    await push(a.engine(), a.repos.outbox);
    final first = await _Phone.adopt(a, phoneB.deviceId);
    expect(await addPatients(first.repos, phoneB, 'pb', 2), [
      'P-7F3A-00001',
      'P-7F3A-00002',
    ]);
    await push(first.engine(), first.repos.outbox);
    await first.close();

    // Same device id, empty database (the counters are gone).
    final again = await _Phone.adopt(a, phoneB.deviceId);
    addTearDown(again.close);
    expect(await addPatients(again.repos, phoneB, 'pb-again', 1), [
      'P-7F3A-00003',
    ]);
    await push(again.engine(), again.repos.outbox);
    expect(serverNumbers(), hasLength(4));
  });

  test('the creating phone, set up again with its device id, stays primary '
      'and numbers above the server', () async {
    await addPatients(a.repos, ctx, 'pa', 4);
    await push(a.engine(), a.repos.outbox);
    final again = await _Phone.adopt(a, deviceId);
    addTearDown(again.close);
    expect(await again.repos.clinics.primaryDeviceId(clinicId), deviceId);
    expect(await addPatients(again.repos, ctx, 'pa-again', 1), ['P-00005']);
    await push(again.engine(), again.repos.outbox);
    expect(serverNumbers(), hasLength(5));
  });

  test('a number two phones minted offline is freed on the losing phone: '
      'its patient is renumbered and its held rows go through', () async {
    await push(a.engine(), a.repos.outbox);
    final b = await _Phone.adopt(a, phoneB.deviceId);
    addTearDown(b.close);
    final c = await _Phone.adopt(a, phoneC.deviceId);
    addTearDown(c.close);

    // Both phones share a device code and mint while offline.
    expect(await addPatients(b.repos, phoneB, 'pb', 1), ['P-7F3A-00001']);
    expect(await c.repos.clinics.nextPatientNumber(phoneC), 'P-7F3A-00001');
    await c.repos.patients.upsert(
      phoneC,
      patient(id: patientId, number: 'P-7F3A-00001'),
    );
    await c.repos.appointments.upsert(phoneC, appointment(chairId: null));

    await push(b.engine(), b.repos.outbox);
    final engineC = c.engine();
    await engineC.pushPending();
    expect(engineC.lastPushReport!.rowsQuarantined, 1);
    expect(await c.repos.outbox.heldCount(clinicId), greaterThan(1));

    // The pull brings B's patient: C's is renumbered instead of the pull
    // failing on the local unique index, and its held rows are queued again.
    await engineC.pullSince(null);
    expect(
      engineC.current.status,
      SyncStatus.idle,
      reason: engineC.current.error,
    );
    expect(await c.repos.outbox.heldCount(clinicId), 0);
    final renumbered = await c.repos.patients.getById(patientId);
    expect(renumbered!.patientNumber, 'P-7F3A-00002');
    final event = (await c.repos.audit.forEntity(
      clinicId,
      'Patient',
      patientId,
    )).last;
    expect(event.reason, contains('renumbered P-7F3A-00002'));
    expect(await c.repos.patients.watchCount(clinicId).first, 2);

    await push(engineC, c.repos.outbox);
    expect(serverNumbers(), {'P-7F3A-00001', 'P-7F3A-00002'});
    expect(a.fake.row('appointments', 'appt-1'), isNotNull);
  });

  test('a clinic hit before the fix recovers: the second phone gives up '
      'the plain number the creating phone holds', () async {
    await addPatients(a.repos, ctx, 'pa', 2);
    await push(a.engine(), a.repos.outbox);
    final b = await _Phone.adopt(a, phoneB.deviceId);
    addTearDown(b.close);
    // An older build on B numbered its patient as if it were primary.
    await b.repos.patients.upsert(
      phoneB,
      patient(id: 'pb-old', number: 'P-00003'),
    );
    // Phone A, offline, took the same number and synced first.
    expect(await addPatients(a.repos, ctx, 'pa-off', 1), ['P-00003']);
    await push(a.engine(), a.repos.outbox);

    final engineB = b.engine();
    await engineB.syncNow();
    expect(
      engineB.current.status,
      SyncStatus.idle,
      reason: engineB.current.error,
    );
    expect(
      (await b.repos.patients.getById('pb-old'))!.patientNumber,
      'P-7F3A-00001',
    );
    await push(engineB, b.repos.outbox);
    expect(serverNumbers(), {'P-00001', 'P-00002', 'P-00003', 'P-7F3A-00001'});
  });

  /// Phone B on an older build claimed the role when it found none and
  /// pushed it; [serverAhead] says whether the server's stamp is later than
  /// phone A's seeded row (normal clocks) or earlier (A's clock ran ahead).
  Future<void> olderBuildClaim({required bool serverAhead}) async {
    await asStageFHClinic(a.env);
    await addPatients(a.repos, ctx, 'pa', 2);
    await push(a.engine(), a.repos.outbox);
    a.fake.seed(
      'settings',
      {
        'clinic_id': clinicId,
        'setting_key': SettingKeys.primaryDeviceId,
        'value_json': phoneB.deviceId,
      },
      updatedAt: serverAhead
          ? FakePostgrest.ts(
              DateTime.now().toUtc().add(const Duration(hours: 1)),
            )
          : null,
    );
  }

  for (final serverAhead in [true, false]) {
    test(
      'a role a second phone already holds on the server stays with it '
      '(${serverAhead ? 'server clock ahead' : 'phone clock ahead'})',
      () async {
        await olderBuildClaim(serverAhead: serverAhead);
        final engineA = a.engine();
        await engineA.pullSince(null);
        expect(
          engineA.current.status,
          SyncStatus.idle,
          reason: engineA.current.error,
        );
        expect(
          await a.repos.clinics.primaryDeviceId(clinicId),
          phoneB.deviceId,
        );
        expect([
          for (final o in await a.repos.outbox.pending(clinicId))
            if (o.rowId == primaryKey) o,
        ], isEmpty);
        expect(await a.repos.clinics.nextPatientNumber(ctx), 'P-DEVI-00001');
        await push(engineA, a.repos.outbox);
        expect(serverPrimary(), phoneB.deviceId);
      },
    );
  }

  test('a patient the user discarded stays off the server when its number '
      'is freed', () async {
    await push(a.engine(), a.repos.outbox);
    final b = await _Phone.adopt(a, phoneB.deviceId);
    addTearDown(b.close);
    final c = await _Phone.adopt(a, phoneC.deviceId);
    addTearDown(c.close);
    await addPatients(b.repos, phoneB, 'pb', 1);
    await c.repos.patients.upsert(
      phoneC,
      patient(id: patientId, number: 'P-7F3A-00001'),
    );
    await push(b.engine(), b.repos.outbox);
    final engineC = c.engine();
    await engineC.pushPending();
    final root = (await c.repos.outbox.held(clinicId)).single;
    await engineC.repair.discardLocalChange(root.id, phoneC);
    expect(await c.repos.outbox.heldCount(clinicId), 0);

    await engineC.pullSince(null);
    expect(
      engineC.current.status,
      SyncStatus.idle,
      reason: engineC.current.error,
    );
    expect(
      (await c.repos.patients.getById(patientId))!.patientNumber,
      'P-7F3A-00002',
    );
    expect(await c.repos.outbox.pendingCount(clinicId), 0);
    await engineC.pushPending();
    expect(a.fake.row('patients', patientId), isNull);
    expect(serverNumbers(), {'P-7F3A-00001'});
  });

  test(
    'one renumber clears every colliding number of the pulled page',
    () async {
      await push(a.engine(), a.repos.outbox);
      final b = await _Phone.adopt(a, phoneB.deviceId);
      addTearDown(b.close);
      final c = await _Phone.adopt(a, phoneC.deviceId);
      addTearDown(c.close);
      await c.repos.patients.upsert(
        phoneC,
        patient(id: patientId, number: 'P-7F3A-00001'),
      );
      expect(await addPatients(b.repos, phoneB, 'pb', 5), [
        for (var i = 1; i <= 5; i++) 'P-7F3A-0000$i',
      ]);
      await push(b.engine(), b.repos.outbox);
      final engineC = c.engine();
      await engineC.syncNow();
      expect(
        engineC.current.status,
        SyncStatus.idle,
        reason: engineC.current.error,
      );
      expect(
        (await c.repos.patients.getById(patientId))!.patientNumber,
        'P-7F3A-00006',
      );
      final renumbers = [
        for (final e in await c.repos.audit.forEntity(
          clinicId,
          'Patient',
          patientId,
        ))
          if (e.reason?.contains('renumbered') ?? false) e,
      ];
      expect(renumbers, hasLength(1));
      await push(engineC, c.repos.outbox);
      expect(serverNumbers(), hasLength(6));
    },
  );
}

/// An empty phone on [SyncTestEnv.fake]'s server that adopted the clinic:
/// its device id and the link recorded as the app does, then the full
/// first pull.
class _Phone {
  _Phone._(this.db, this.client)
    : repos = DriftRepositories(db),
      state = DriftSyncStateRepository(db);

  final AppDatabase db;
  final SupabaseClient client;
  final DriftRepositories repos;
  final DriftSyncStateRepository state;

  static Future<_Phone> adopt(SyncTestEnv server, String deviceId) async {
    final db = AppDatabase.inMemory();
    final client = SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      httpClient: server.fake.client,
      accessToken: () async => 'test-access-token',
    );
    final phone = _Phone._(db, client);
    await phone.state.write(SyncStateKeys.deviceId, deviceId);
    await phone.state.write(SyncStateKeys.linkedClinicId, clinicId);
    final engine = phone.engine();
    await engine.pullSince(null);
    expect(
      engine.current.status,
      SyncStatus.idle,
      reason: engine.current.error,
    );
    return phone;
  }

  SupabaseSyncEngine engine() => SupabaseSyncEngine(
    client: client,
    db: db,
    clinicId: clinicId,
    accessTokenProvider: () async => 'test-access-token',
    sleep: (_) async {},
  );

  Future<void> close() async {
    await client.dispose();
    await db.close();
  }
}
