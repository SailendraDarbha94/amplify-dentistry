import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_helpers.dart';

/// Refusals by row-level security (42501, 403) are put to the server
/// before anything is quarantined (`SyncAccess`, README "Refusals by
/// row-level security"): an account it no longer lists as an active member
/// stops the push with every entry pending; a member whose role may not
/// write a billing or owner-only table has that table held for an account
/// whose role may; any other refusal is quarantined as before.
void main() {
  const ownerUser = 'user-1';
  const associateId = 'member-2';
  const associateUser = 'user-2';
  const receptionistId = 'member-3';
  const receptionistUser = 'user-3';

  /// What row-level security refuses an associate and a receptionist
  /// (supabase/migrations/0002_rls.sql: billing for owner and receptionist,
  /// clinic and staff edits for the owner).
  const ownerOnly = {'clinics': 403, 'clinic_members': 403};
  const refusedForAssociate = {
    ...ownerOnly,
    'invoices': 403,
    'payments': 403,
    'adjustments': 403,
    'ledger_entries': 403,
  };

  late SyncTestEnv s;

  ClinicMember member(String id, ClinicRole role) => ClinicMember(
    id: id,
    clinicId: clinicId,
    displayName: role.name,
    role: role,
    phone: '9000000099',
    createdAt: t0,
    updatedAt: t0,
  );

  setUp(() async {
    s = await SyncTestEnv.open();
    await s.repos.clinics.upsertMember(
      ctx,
      member(associateId, ClinicRole.associateDentist),
    );
    await s.repos.clinics.upsertMember(
      ctx,
      member(receptionistId, ClinicRole.receptionist),
    );
    // The owner's phone synced once; each member then claimed an account.
    await s.linkAs(dentistId, ownerUser);
    final first = s.engine(sessionUserId: () => ownerUser);
    await first.pushPending();
    expect(await s.pendingCount(), 0);
    await first.dispose();
    s.bindOnServer(dentistId, ownerUser);
    s.bindOnServer(associateId, associateUser);
    s.bindOnServer(receptionistId, receptionistUser);
    s.fake.requests.clear();
    s.fake.upserts.clear();
  });
  tearDown(() => s.close());

  Future<void> addPatients(Iterable<int> numbers) async {
    for (final i in numbers) {
      await s.repos.patients.upsert(
        ctx,
        patient(id: 'patient-$i', number: 'P-0000$i', phone: '900000001$i'),
      );
    }
  }

  Future<List<OutboxEntry>> unacked() async => [
    for (final e in await s.db.select(s.db.syncOutbox).get())
      if (e.ackedAt == null) e,
  ];

  group('no longer a member', () {
    test('a refusal stops the push with every entry pending and nothing '
        'quarantined', () async {
      // The owner unlinks this account on another phone (0012): row-level
      // security now refuses every write and hides every row from it.
      s.fake.row('clinic_members', dentistId)!['user_id'] = null;
      s.fake.rejectTables.addAll({for (final t in syncTables) t.name: 403});
      await addPatients([2, 3]);
      final engine = s.engine(sessionUserId: () => ownerUser);
      await engine.syncNow();

      expect(engine.current.status, SyncStatus.error);
      expect(engine.current.accessLost, isTrue);
      expect(engine.current.error, contains('can no longer sync this clinic'));
      expect(await s.repos.outbox.heldCount(clinicId), 0);
      expect(await s.repos.outbox.roleHolds(clinicId), isEmpty);
      final pending = await s.repos.outbox.pending(clinicId);
      expect(
        pending.map((e) => e.rowId),
        unorderedEquals(['patient-2', 'patient-3']),
      );
      expect(pending.every((e) => e.attempts == 0), isTrue);
      expect(pending.every((e) => e.lastError == null), isTrue);
      // One refused batch (not re-sent row by row), one membership check
      // for this account, and no pull.
      expect(s.fake.requests.where((r) => r.method == 'POST'), hasLength(1));
      final asked = s.fake.requests.where((r) => r.method == 'GET').single;
      expect(asked.table, 'clinic_members');
      expect(asked.query, containsPair('clinic_id', 'eq.$clinicId'));
      expect(asked.query, containsPair('user_id', 'eq.$ownerUser'));
      expect(asked.query, containsPair('is_active', 'eq.true'));

      // Invited back: the next run sends the rows and clears the state.
      s.fake.row('clinic_members', dentistId)!['user_id'] = ownerUser;
      s.fake.rejectTables.clear();
      await engine.syncNow();
      expect(
        engine.current.status,
        SyncStatus.idle,
        reason: engine.current.error,
      );
      expect(engine.current.accessLost, isFalse);
      expect(await s.pendingCount(), 0);
      expect(s.fake.row('patients', 'patient-3'), isNotNull);
      await engine.dispose();
    });

    test('a deactivated member: the same', () async {
      s.fake.row('clinic_members', dentistId)!['is_active'] = false;
      s.fake.rejectTables.addAll({for (final t in syncTables) t.name: 403});
      await addPatients([2]);
      final engine = s.engine(sessionUserId: () => ownerUser);
      await engine.pushPending();
      expect(engine.current.accessLost, isTrue);
      expect(await s.repos.outbox.heldCount(clinicId), 0);
      expect(await s.pendingCount(), 1);
      await engine.dispose();
    });

    test('a membership that cannot be checked stops the push as offline, '
        'the rows pending', () async {
      await addPatients([2]);
      // The upsert is refused, then the check finds the server unreachable
      // (502: postgrest itself retries a GET only on 503 and 520).
      s.fake.failNext.addAll([403, 502]);
      final engine = s.engine(sessionUserId: () => ownerUser);
      await engine.pushPending();
      expect(engine.current.status, SyncStatus.offline);
      expect(engine.current.accessLost, isFalse);
      expect(await s.repos.outbox.heldCount(clinicId), 0);
      expect(await s.pendingCount(), 1);
      expect(s.fake.requestsFor('clinic_members', method: 'GET'), hasLength(1));
      await engine.dispose();
    });
  });

  test('a refusal the membership does not explain is quarantined, the '
      'server asked once', () async {
    await addPatients([2, 3, 4]);
    s.fake.rejectRows['patient-2'] = 403;
    s.fake.rejectRows['patient-3'] = 403;
    final engine = s.engine(sessionUserId: () => ownerUser);
    await engine.pushPending();
    expect(
      engine.current.status,
      SyncStatus.idle,
      reason: engine.current.error,
    );
    expect(engine.current.accessLost, isFalse);
    final held = await s.repos.outbox.held(clinicId);
    expect(
      held.map((e) => e.rowId),
      unorderedEquals(['patient-2', 'patient-3']),
    );
    expect(held.every((e) => e.status == OutboxStatus.quarantined), isTrue);
    expect(held.every((e) => e.serverStatusCode == 403), isTrue);
    expect(s.fake.row('patients', 'patient-4'), isNotNull);
    expect(s.fake.requestsFor('clinic_members', method: 'GET'), hasLength(1));
    expect(await s.repos.outbox.roleHolds(clinicId), isEmpty);
    await engine.dispose();
  });

  group('a role that may not write the table', () {
    /// What the owner changed on this phone and could not send before
    /// signing out: a clinic edit, a draft invoice, an advance payment
    /// (with its ledger posting) and a patient edit.
    Future<void> ownerChangesLeftBehind() async {
      await s.repos.clinics.updateClinic(
        ctx,
        clinic().copyWith(name: 'Smile Dental Studio'),
      );
      await s.repos.billing.saveDraft(ctx, draftInvoice());
      await s.repos.billing.recordPayment(ctx, payment(invoiceId: null));
      await s.repos.patients.upsert(ctx, patient(firstName: 'Anil K.'));
    }

    /// The associate signs in on the owner's phone and pushes.
    Future<SupabaseSyncEngine> associatePushes() async {
      await ownerChangesLeftBehind();
      await s.linkAs(associateId, associateUser);
      s.fake.rejectTables.addAll(refusedForAssociate);
      final engine = s.engine(sessionUserId: () => associateUser);
      await engine.pushPending();
      return engine;
    }

    test('billing and owner-only rows wait for an account that may write '
        'them; the rest syncs', () async {
      final engine = await associatePushes();
      expect(
        engine.current.status,
        SyncStatus.idle,
        reason: engine.current.error,
      );
      expect(engine.current.accessLost, isFalse);
      // Nothing needs attention and nothing waits for the next run.
      expect(await s.repos.outbox.heldCount(clinicId), 0);
      expect(await s.pendingCount(), 0);
      expect(await engine.repair.listProblems(), isEmpty);
      final holds = await s.repos.outbox.roleHolds(clinicId);
      expect(
        [for (final h in holds) (h.writers, h.rows)],
        [(SyncWriters.billing, 3), (SyncWriters.owner, 1)],
      );
      final waiting = await unacked();
      expect(
        {for (final e in waiting) e.targetTable},
        {'clinics', 'invoices', 'payments', 'ledger_entries'},
      );
      for (final e in waiting) {
        expect(e.status, OutboxStatus.awaitingRole);
        expect(e.serverStatusCode, 403);
        expect(e.lastError, contains('42501'));
      }
      expect(engine.lastPushReport!.entriesAwaitingRole, waiting.length);
      expect(engine.lastPushReport!.rowsQuarantined, 0);
      // The patient went; the clinic edit and the billing rows did not.
      expect(s.fake.row('patients', patientId)!['first_name'], 'Anil K.');
      expect(s.fake.rows('invoices'), isEmpty);
      expect(s.fake.row('clinics', clinicId)!['name'], 'Smile Dental');
      // One question to the server; each refused table tried once.
      expect(s.fake.requestsFor('clinic_members', method: 'GET'), hasLength(1));
      for (final t in ['clinics', 'invoices', 'payments', 'ledger_entries']) {
        expect(s.fake.upserts[t], 1, reason: t);
      }

      // Later pushes by the same member try none of them again.
      s.fake.requests.clear();
      await s.repos.patients.upsert(ctx, patient(firstName: 'Anil'));
      await engine.pushPending();
      expect({for (final r in s.fake.requests) r.table}, {'patients'});
      expect(await s.repos.outbox.roleHolds(clinicId), holds);

      // A held row still protects its local copy on pull.
      s.fake.row('clinics', clinicId)!
        ..['name'] = 'Changed elsewhere'
        ..['updated_at'] = s.fake.nextTimestamp();
      await engine.pullSince(null);
      expect(
        (await s.repos.clinics.getClinic(clinicId))!.name,
        'Smile Dental Studio',
      );
      await engine.dispose();
    });

    test('a receptionist linked later sends the billing rows; the clinic '
        'edit waits for the owner', () async {
      final associate = await associatePushes();
      await associate.dispose();

      // The receptionist signs in on this phone (`RemoteClinicLinker.relink`).
      await s.linkAs(receptionistId, receptionistUser);
      s.fake.rejectTables
        ..clear()
        ..addAll(ownerOnly);
      final receptionist = s.engine(sessionUserId: () => receptionistUser);
      await receptionist.pushPending();
      expect(
        receptionist.current.status,
        SyncStatus.idle,
        reason: receptionist.current.error,
      );
      expect(receptionist.lastPushReport!.entriesReleased, 3);
      expect(s.fake.rows('invoices'), hasLength(1));
      expect(s.fake.rows('payments'), hasLength(1));
      expect(s.fake.rows('ledger_entries'), hasLength(1));
      final holds = await s.repos.outbox.roleHolds(clinicId);
      expect(holds.single.writers, SyncWriters.owner);
      expect(holds.single.rows, 1);
      expect(s.fake.upserts['clinics'], 1, reason: 'not tried again');
      await receptionist.dispose();

      // The owner signs in again: the clinic edit goes too.
      await s.linkAs(dentistId, ownerUser);
      s.fake.rejectTables.clear();
      final owner = s.engine(sessionUserId: () => ownerUser);
      await owner.pushPending();
      expect(owner.lastPushReport!.entriesReleased, greaterThan(0));
      expect(await s.repos.outbox.roleHolds(clinicId), isEmpty);
      expect(await unacked(), isEmpty);
      expect(s.fake.row('clinics', clinicId)!['name'], 'Smile Dental Studio');
      await owner.dispose();
    });

    test('a role granted on the server releases the rows once a pull has '
        'brought it', () async {
      final engine = await associatePushes();
      // The owner makes the associate a receptionist on another phone.
      s.fake.row('clinic_members', associateId)!
        ..['role'] = ClinicRole.receptionist.name
        ..['updated_at'] = s.fake.nextTimestamp();
      s.fake.rejectTables
        ..clear()
        ..addAll(ownerOnly);
      // This run's push still knows the old role; its pull brings the new.
      await engine.syncNow();
      expect(s.fake.rows('invoices'), isEmpty);
      expect(
        (await s.repos.clinics.getMember(associateId))!.role,
        ClinicRole.receptionist,
      );
      await engine.syncNow();
      expect(s.fake.rows('invoices'), hasLength(1));
      expect(
        (await s.repos.outbox.roleHolds(clinicId)).single.writers,
        SyncWriters.owner,
      );
      await engine.dispose();
    });

    test('a billing row refused while the account may write billing stays '
        'quarantined', () async {
      await s.repos.billing.saveDraft(ctx, draftInvoice());
      s.fake.rejectRows['inv-1'] = 403;
      final engine = s.engine(sessionUserId: () => ownerUser);
      await engine.pushPending();
      final held = (await s.repos.outbox.held(clinicId)).single;
      expect(held.targetTable, 'invoices');
      expect(held.status, OutboxStatus.quarantined);
      expect(held.serverStatusCode, 403);
      expect(await s.repos.outbox.roleHolds(clinicId), isEmpty);
      await engine.dispose();
    });
  });

  group('discard', () {
    test('under an account the server no longer lists: refused, nothing '
        'discarded', () async {
      await s.repos.patients.upsert(ctx, patient(firstName: 'Local'));
      s.fake.rejectRows[patientId] = 409;
      final engine = s.engine(sessionUserId: () => ownerUser);
      await engine.pushPending();
      final problem = (await engine.repair.listProblems()).single;
      s.fake.row('clinic_members', dentistId)!['user_id'] = null;

      await expectLater(
        engine.repair.discardLocalChange(problem.id, ctx),
        throwsA(
          isA<SyncFailure>().having(
            (f) => f.kind,
            'kind',
            SyncFailureKind.noAccess,
          ),
        ),
      );
      expect(
        (await s.repos.outbox.byId(problem.id))!.status,
        OutboxStatus.quarantined,
      );
      expect(await engine.repair.rejectedRows(), isEmpty);
      expect((await s.repos.patients.getById(patientId))!.firstName, 'Local');
      await engine.dispose();
    });

    test('a billing row, by a member whose role may not write billing: '
        'refused', () async {
      await s.repos.billing.saveDraft(ctx, draftInvoice());
      s.fake.rejectRows['inv-1'] = 409;
      final owner = s.engine(sessionUserId: () => ownerUser);
      await owner.pushPending();
      await owner.dispose();
      final id = (await s.repos.outbox.held(clinicId)).single.id;

      await s.linkAs(associateId, associateUser);
      final associate = s.engine(sessionUserId: () => associateUser);
      await expectLater(
        associate.repair.discardLocalChange(id, ctx),
        throwsA(
          isA<SyncFailure>().having(
            (f) => f.message,
            'message',
            contains('an owner or receptionist account'),
          ),
        ),
      );
      expect((await s.repos.outbox.byId(id))!.status, OutboxStatus.quarantined);
      await associate.dispose();
    });
  });

  test('the restricted tables and roles match the RLS migration', () {
    final sql = File('../../supabase/migrations/0002_rls.sql')
        .readAsStringSync();
    Set<String> quoted(String text, RegExp item) => {
      for (final m in item.allMatches(text)) m.group(1)!,
    };
    final names = RegExp(r"'(\w+)'");
    String arrayOf(String name) =>
        RegExp('$name constant text\\[\\] := array\\[([^\\]]*)\\]')
            .firstMatch(sql)!
            .group(1)!;

    expect(
      quoted(arrayOf('financial_tables'), names),
      SyncWriters.billing.tables.toSet(),
    );
    final billingInsert = RegExp(
      r'for insert to authenticated\s+with check \(clinic_id in \(select '
      r"app\.clinic_ids_with_role\(([^)]*)\)\)\)',\s*t \|\| "
      r"'_insert_billing_roles'",
    ).firstMatch(sql)!;
    expect(quoted(billingInsert.group(1)!, RegExp(r"''(\w+)''")), {
      for (final r in SyncWriters.billing.roles!) r.name,
    });
    for (final policy in [
      'clinics_update_owner',
      'clinic_members_update_owner',
    ]) {
      final m = RegExp(
        'create policy $policy on public\\.(\\w+)[^;]*?'
        "clinic_ids_with_role\\('(\\w+)'\\)",
      ).firstMatch(sql)!;
      expect(syncTablesByName[m.group(1)]!.writers, SyncWriters.owner);
      expect([for (final r in SyncWriters.owner.roles!) r.name], [m.group(2)]);
    }
    // Every other synced table is written by any active member: the tenant
    // tables loop, the catalogue and audit policies here, settings in 0006.
    final members = {
      ...quoted(arrayOf('tenant_tables'), names),
      'catalog_items',
      'drugs',
      'audit_events',
      'settings',
    };
    for (final t in syncTables) {
      if (t.writers.isRestricted) continue;
      expect(members, contains(t.name), reason: '${t.name} writers');
    }
  });
}
