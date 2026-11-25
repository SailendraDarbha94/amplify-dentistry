import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Numbering on a clinic with several phones (README.md, "Numbering"):
/// what clinic creation queues for the server, who may take the primary
/// role, and the floors that keep a restarted counter off taken numbers.
void main() {
  late TestEnv env;

  setUp(() async => env = await TestEnv.open(withPatient: false));
  tearDown(() => env.close());

  // A phone that adopted the clinic (device code 7F3A).
  const second = ActorContext(
    clinicId: clinicId,
    actorId: dentistId,
    deviceId: '7f3a9c2e-0000-4000-8000-000000000002',
  );
  const primaryKey = '$clinicId:${SettingKeys.primaryDeviceId}';

  Future<void> addPatient(String id, String number) =>
      env.repos.patients.upsert(ctx, patient(id: id, number: number));

  Future<List<OutboxEntry>> settingsOutbox() async => [
    for (final o in await env.repos.outbox.pending(clinicId))
      if (o.targetTable == 'settings') o,
  ];

  /// Makes the clinic's `device.primary` look only seeded: no audit event,
  /// no outbox row.
  Future<void> forgetPrimaryWasQueued() async {
    await env.db.customStatement(
      "DELETE FROM audit_events WHERE entity_id = '$primaryKey'",
    );
    await env.db.customStatement(
      "DELETE FROM sync_outbox WHERE row_id = '$primaryKey'",
    );
  }

  group('clinic creation', () {
    test('queues the clinic-wide defaults; counters stay local', () async {
      final queued = (await settingsOutbox()).map((o) => o.rowId).toSet();
      expect(queued, {
        '$clinicId:${SettingKeys.gstRates}',
        '$clinicId:${SettingKeys.notation}',
        primaryKey,
      });
      final clinics = env.repos.clinics;
      expect(
        await clinics.getSetting(clinicId, SettingKeys.patientNumberCounter),
        counterToJson(0),
      );
      final primaryEvents = await env.repos.audit.forEntity(
        clinicId,
        'Setting',
        primaryKey,
      );
      expect(primaryEvents.single.action, AuditAction.settingsChange);
      expect(primaryEvents.single.deviceId, deviceId);
      // The clinic's own create event names the creating device.
      final created = await env.repos.audit.forEntity(
        clinicId,
        'Clinic',
        clinicId,
      );
      expect(created.single.deviceId, deviceId);
      // A counter advanced by minting is never queued either.
      await clinics.nextPatientNumber(ctx);
      await clinics.nextPatientNumber(second);
      expect(
        (await settingsOutbox()).where((o) => o.rowId.contains('counter.')),
        isEmpty,
      );
    });
  });

  group('primary device', () {
    test('a phone that did not create the clinic never claims it', () async {
      await env.db.customStatement(
        "DELETE FROM settings WHERE setting_key = 'device.primary'",
      );
      final queuedBefore = (await settingsOutbox()).length;
      final clinics = env.repos.clinics;
      expect(await clinics.nextPatientNumber(second), 'P-7F3A-00001');
      expect(await clinics.nextPatientNumber(second), 'P-7F3A-00002');
      expect(await clinics.primaryDeviceId(clinicId), isNull);
      expect(await settingsOutbox(), hasLength(queuedBefore));
      expect(await clinics.publishPrimaryDevice(second), isFalse);
    });

    test('the creating phone acts as primary of a clinic with no recorded '
        'primary, without recording it', () async {
      // A clinic created before `device.primary` existed (Stages A-E).
      await env.db.customStatement(
        "DELETE FROM settings WHERE setting_key = 'device.primary'",
      );
      await forgetPrimaryWasQueued();
      final clinics = env.repos.clinics;
      expect(await clinics.nextPatientNumber(ctx), 'P-00001');
      expect(await clinics.nextPatientNumber(ctx), 'P-00002');
      // Recording waits for a pull, against the server's value.
      expect(await clinics.primaryDeviceId(clinicId), isNull);
      expect(
        (await settingsOutbox()).where((o) => o.rowId == primaryKey),
        isEmpty,
      );
      final drift = DriftClinicRepository(env.db);
      expect(await drift.wouldPublishPrimaryDevice(ctx), isTrue);
      expect(await drift.wouldPublishPrimaryDevice(second), isFalse);
    });

    test('a primary taken from the server replaces a seeded one, with no '
        'audit event or outbox row', () async {
      await forgetPrimaryWasQueued();
      final drift = DriftClinicRepository(env.db);
      await drift.acceptPrimaryDevice(clinicId, second.deviceId, updatedAt: t0);
      expect(await drift.primaryDeviceId(clinicId), second.deviceId);
      expect(await drift.wouldPublishPrimaryDevice(ctx), isFalse);
      expect(await settingsOutbox(), hasLength(2), reason: 'gst and notation');
      expect(
        await env.repos.audit.forEntity(clinicId, 'Setting', primaryKey),
        isEmpty,
      );
      expect(await drift.nextPatientNumber(ctx), 'P-DEVI-00001');
    });

    test('a patient saved without a number gets the next one', () async {
      final r = env.repos;
      final first = await r.patients.upsert(
        ctx,
        patient(id: 'p-a', number: ''),
      );
      final again = await r.patients.upsert(
        ctx,
        patient(id: 'p-b', number: '', phone: '9000000008'),
      );
      expect(first.patientNumber, 'P-00001');
      expect(again.patientNumber, 'P-00002');
      final quick = await r.patients.upsert(
        second,
        patient(id: 'p-c', number: '', phone: '9000000009'),
      );
      expect(quick.patientNumber, 'P-7F3A-00001');
    });

    test('a mint clears numbers about to be written', () async {
      final drift = DriftClinicRepository(env.db);
      await addPatient('p-a', 'P-00003');
      expect(
        await drift.mintPatientNumber(
          ctx,
          alsoTaken: ['P-00007', 'P-7F3A-00099'],
        ),
        'P-00008',
      );
      expect(
        await drift.mintPatientNumber(second, alsoTaken: ['P-7F3A-00099']),
        'P-7F3A-00100',
      );
    });

    test('publishes a primary that was only seeded, once', () async {
      await forgetPrimaryWasQueued();
      final clinics = env.repos.clinics;
      expect(await clinics.publishPrimaryDevice(second), isFalse);
      expect(await clinics.publishPrimaryDevice(ctx), isTrue);
      final queued = (await settingsOutbox()).where(
        (o) => o.rowId == primaryKey,
      );
      expect(queued.single.payload['value'], stringSettingToJson(deviceId));
      expect(await clinics.publishPrimaryDevice(ctx), isFalse);
      expect(
        (await settingsOutbox()).where((o) => o.rowId == primaryKey),
        hasLength(1),
      );
      expect(await clinics.primaryDeviceId(clinicId), deviceId);
    });

    test('a phone made primary elsewhere mints plain numbers above the floor '
        'and publishes nothing', () async {
      await addPatient('p-a', 'P-00031');
      // The role moved to `second` on another phone and arrived by pull:
      // no audit event, no outbox row.
      await forgetPrimaryWasQueued();
      await env.db.customStatement(
        "UPDATE settings SET value_json = '\"${second.deviceId}\"' "
        "WHERE setting_key = 'device.primary'",
      );
      final clinics = env.repos.clinics;
      expect(await clinics.publishPrimaryDevice(second), isFalse);
      expect(await clinics.nextPatientNumber(second), 'P-00032');
      expect(await clinics.publishPrimaryDevice(ctx), isFalse);
      expect(await clinics.nextPatientNumber(ctx), 'P-DEVI-00001');
      expect(await settingsOutbox(), hasLength(2), reason: 'gst and notation');
    });
  });

  group('floors', () {
    test('plain numbers continue above the highest P- number', () async {
      await addPatient('p-a', 'P-00007');
      // Coded numbers, also with an all-digit device code, do not count.
      await addPatient('p-b', 'P-1234-00099');
      await addPatient('p-c', 'P-7F3A-00050');
      expect(await env.repos.clinics.nextPatientNumber(ctx), 'P-00008');
    });

    test('numbers past 99999 compare numerically', () async {
      await addPatient('p-a', 'P-99999');
      await addPatient('p-b', 'P-100000');
      expect(await env.repos.clinics.nextPatientNumber(ctx), 'P-100001');
    });

    test('text that a counter cannot mint is ignored', () async {
      await addPatient('p-a', 'P-1234567890');
      await addPatient('p-b', 'P-00012a');
      await addPatient('p-c', 'p-00500');
      await addPatient('p-d', 'OLD-00900');
      expect(await env.repos.clinics.nextPatientNumber(ctx), 'P-00001');
    });

    test('a counter ahead of the rows keeps counting', () async {
      final clinics = env.repos.clinics;
      expect(await clinics.nextPatientNumber(ctx), 'P-00001');
      expect(await clinics.nextPatientNumber(ctx), 'P-00002');
      await addPatient('p-a', 'P-00001');
      expect(await clinics.nextPatientNumber(ctx), 'P-00003');
    });

    test("coded numbers continue above this code's highest number", () async {
      await addPatient('p-a', 'P-7F3A-00004');
      await addPatient('p-b', 'P-00009');
      await addPatient('p-c', 'P-7F3B-00020');
      expect(await env.repos.clinics.nextPatientNumber(second), 'P-7F3A-00005');
    });

    test("draft numbers continue above this code's highest draft", () async {
      final r = env.repos;
      await r.patients.upsert(ctx, patient());
      await r.billing.saveDraft(
        ctx,
        draftInvoice(number: 'DRAFT-INV-202609-DEVI-0041'),
      );
      await r.billing.saveDraft(
        ctx,
        draftInvoice(id: 'inv-2', number: 'DRAFT-INV-202610-7F3A-0100'),
      );
      await r.billing.saveDraft(
        ctx,
        draftInvoice(id: 'inv-3', number: 'INV/2026-27/0900'),
      );
      expect(
        await r.clinics.nextDraftInvoiceNumber(ctx, now: t0),
        'DRAFT-INV-202610-DEVI-0042',
      );
      expect(
        await r.clinics.nextDraftInvoiceNumber(second, now: t0),
        'DRAFT-INV-202610-7F3A-0101',
      );
      await r.treatmentPlans.issueEstimate(
        ctx,
        Estimate(
          id: 'est-1',
          clinicId: clinicId,
          patientId: patientId,
          version: 1,
          number: 'DRAFT-EST-202609-DEVI-0007',
          subtotal: const Money.zero(),
          discountTotal: const Money.zero(),
          taxTotal: const Money.zero(),
          grandTotal: const Money.zero(),
          issuedAt: t0,
          issuedBy: dentistId,
          createdAt: t0,
        ),
      );
      expect(
        await r.clinics.nextDraftEstimateNumber(ctx, now: t0),
        'DRAFT-EST-202610-DEVI-0008',
      );
    });

    test('cycle numbers are coded off the primary and continue above the '
        'register', () async {
      final compliance = env.repos.compliance;
      // Loads other phones logged, as the pull brings them.
      await compliance.recordCycle(ctx, cycle(number: 'SC-00012'));
      await compliance.recordCycle(
        ctx,
        cycle(id: 'cyc-b', number: 'SC-7F3A-00004'),
      );
      final onSecond = await compliance.recordCycle(
        second,
        cycle(id: 'cyc-2', number: ''),
      );
      expect(onSecond.cycleNumber, 'SC-7F3A-00005');
      final onPrimary = await compliance.recordCycle(
        ctx,
        cycle(id: 'cyc-3', number: ''),
      );
      expect(onPrimary.cycleNumber, 'SC-00013');
    });

    test('cycle numbers past 99999 compare numerically', () async {
      final compliance = env.repos.compliance;
      await compliance.recordCycle(ctx, cycle(number: 'SC-99999'));
      await compliance.recordCycle(
        ctx,
        cycle(id: 'cyc-b', number: 'SC-100000'),
      );
      final next = await compliance.recordCycle(
        ctx,
        cycle(id: 'cyc-2', number: ''),
      );
      expect(next.cycleNumber, 'SC-100001');
    });

    test('an all-digit device code has its own coded floor', () async {
      const digits = ActorContext(
        clinicId: clinicId,
        actorId: dentistId,
        deviceId: '1234abcd-0000-4000-8000-000000000003',
      );
      await addPatient('p-a', 'P-1234-00007');
      await addPatient('p-b', 'P-00040');
      expect(await env.repos.clinics.nextPatientNumber(digits), 'P-1234-00008');
      expect(await env.repos.clinics.nextPatientNumber(ctx), 'P-00041');
    });

    test('a deactivated patient still holds its number', () async {
      await addPatient('p-a', 'P-00009');
      await env.repos.patients.deactivate(ctx, 'p-a');
      expect(await env.repos.clinics.nextPatientNumber(ctx), 'P-00010');
    });

    test("another clinic's numbers are ignored", () async {
      const otherClinic = 'clinic-2';
      const other = ActorContext(
        clinicId: otherClinic,
        actorId: dentistId,
        deviceId: deviceId,
      );
      await env.repos.clinics.createClinic(
        other,
        Clinic.fromJson({...clinic().toJson(), 'id': otherClinic}),
      );
      await env.repos.patients.upsert(
        other,
        Patient.fromJson({
          ...patient(id: 'p-other', number: 'P-00500').toJson(),
          'clinicId': otherClinic,
        }),
      );
      expect(await env.repos.clinics.nextPatientNumber(ctx), 'P-00001');
      expect(await env.repos.clinics.nextPatientNumber(other), 'P-00501');
    });
  });

  group('older clinics', () {
    test('a Stage F-H clinic publishes only its primary device', () async {
      await asStageFHClinic(env);
      final clinics = env.repos.clinics;
      expect(await settingsOutbox(), isEmpty);
      expect(await clinics.publishPrimaryDevice(second), isFalse);
      expect(await clinics.publishPrimaryDevice(ctx), isTrue);
      expect((await settingsOutbox()).map((o) => o.rowId), [primaryKey]);
      for (final key in [SettingKeys.gstRates, SettingKeys.notation]) {
        expect(
          await env.repos.audit.forEntity(
            clinicId,
            'Setting',
            '$clinicId:$key',
          ),
          isEmpty,
        );
      }
      expect(await clinics.publishPrimaryDevice(ctx), isFalse);
      expect(await settingsOutbox(), hasLength(1));
    });

    test('the creating phone claims a primary nobody recorded', () async {
      await asStageFHClinic(env);
      await env.db.customStatement(
        "DELETE FROM settings WHERE setting_key = 'device.primary'",
      );
      final clinics = env.repos.clinics;
      expect(await clinics.publishPrimaryDevice(second), isFalse);
      expect(await clinics.primaryDeviceId(clinicId), isNull);
      expect(await clinics.publishPrimaryDevice(ctx), isTrue);
      expect(await clinics.primaryDeviceId(clinicId), deviceId);
      expect((await settingsOutbox()).map((o) => o.rowId), [primaryKey]);
    });

    test('an unset GST history or notation reads as what the creating phone '
        'seeded', () async {
      await env.db.customStatement(
        "DELETE FROM settings WHERE setting_key IN ('gst.rates', "
        "'display.notation')",
      );
      final clinics = env.repos.clinics;
      expect(
        (await clinics.loadGstRates(clinicId)).map((r) => r.gstClass).toSet(),
        GstClass.values.toSet(),
      );
      await clinics.updateClinic(
        ctx,
        clinic().copyWith(defaultNotation: ToothNotation.universal),
      );
      expect(await clinics.loadNotation(clinicId), ToothNotation.universal);
    });
  });
}
