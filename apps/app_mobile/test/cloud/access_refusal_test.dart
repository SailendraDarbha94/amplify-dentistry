import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/clinic_link.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/core/sync_banner.dart';
import 'package:ampdent_mobile/core/sync_repair.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cloud_test_support.dart';

/// The server refuses a write by row-level security (packages/data/README.md,
/// "Refusals by row-level security"): for an account it no longer lists as
/// a member the sync stops with nothing held back and the not-a-member card
/// shows; for a member whose role may not write the table, the rows wait
/// for an account whose role may.
void main() {
  const associateId = 'member-asha';
  const associateUser = 'user-asha';
  const receptionistId = 'member-priya';
  const receptionistUser = 'user-priya';
  final now = DateTime.utc(2026, 11, 2, 10);
  late FakeSupabase fake;
  late AppTestEnv env;

  setUp(() async {
    fake = FakeSupabase();
    env = await openCloudEnv(fake, withPatient: true);
    // Staff the owner added on this phone; each has since claimed an
    // account with an invite code.
    await env.repos.clinics.upsertMember(
      testCtx,
      remoteStaff(
        associateId,
        testClinicId,
        displayName: 'Dr. Asha',
        role: ClinicRole.associateDentist,
      ),
    );
    await env.repos.clinics.upsertMember(
      testCtx,
      remoteStaff(receptionistId, testClinicId),
    );
    await signIn(env.container, fake);
    // The owner confirms creating the never-linked clinic on the server.
    final linked = await linkAsOwner(env.container);
    expect(linked.phase, LinkPhase.linked, reason: linked.error);
    await env.container.read(syncNowProvider)();
    expect(await env.repos.outbox.pendingCount(testClinicId), 0);
    fake.row('clinic_members', associateId)!['user_id'] = associateUser;
    fake.row('clinic_members', receptionistId)!['user_id'] = receptionistUser;
    // From here the fake refuses writes the way row-level security does.
    fake
      ..rejectNonMemberWrites = true
      ..rejectRoleWrites = true
      ..calls.clear();
  });
  tearDown(() => env.close());

  List<FakeCall> writes() => [
    for (final c in fake.calls)
      if (c.method == 'POST' && syncTablesByName.containsKey(c.path)) c,
  ];

  /// The link state once [done] holds: the engine's report starts the link
  /// check without awaiting it.
  Future<ClinicLinkState> linkWhen(bool Function(ClinicLinkState) done) async {
    for (var i = 0; i < 100; i++) {
      final state = env.container.read(clinicLinkProvider);
      if (done(state)) return state;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return env.container.read(clinicLinkProvider);
  }

  Future<ClinicLinkState> signInAndLink(String email, String userId) async {
    await signInAs(env.container, fake, email: email, userId: userId);
    return runLink(env.container);
  }

  test('a membership revoked while signed in: the sync stops with every '
      'change pending, and the not-a-member card shows', () async {
    // The owner unlinks this account on another phone (0012) while it stays
    // signed in here.
    fake.row('clinic_members', testDentistId)!['user_id'] = null;
    await env.repos.patients.upsert(
      testCtx,
      testPatient(
        id: 'patient-2',
        patientNumber: await env.repos.clinics.nextPatientNumber(testCtx),
        phone: '+919811111114',
      ),
    );
    final engine = env.container.read(syncEngineProvider);
    await env.container.read(syncNowProvider)();
    expect(engine.current.accessLost, isTrue);
    expect(engine.current.status, SyncStatus.error);

    final link = await linkWhen((l) => l.phase == LinkPhase.choosing);
    expect(link.conflict, LinkConflict.notAMember);
    expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());
    // Nothing held back as a rejection, nothing counted as an attempt.
    expect(await env.repos.outbox.heldCount(testClinicId), 0);
    final pending = await env.repos.outbox.pending(testClinicId);
    expect(pending.single.rowId, 'patient-2');
    expect(pending.single.attempts, 0);
    expect(writes(), hasLength(1), reason: 'the refused write, once');
    // The engine asked about this clinic; the link check listed the account.
    final asked = fake.callsTo('clinic_members', method: 'GET');
    expect(asked.first.query, containsPair('clinic_id', 'eq.$testClinicId'));
    expect(asked.last.query, containsPair('user_id', 'eq.${fake.userId}'));
    expect(asked.last.query.containsKey('clinic_id'), isFalse);
    // The shell keeps saying so with the sync off.
    final banner = syncBannerSpec(
      SyncState(status: SyncStatus.disabled, pendingCount: pending.length),
      strings: AppStrings.en,
      now: now,
      accessLost: true,
    )!;
    expect(banner.text, MobileStrings.accountCannotSync);
    expect(banner.opensSignIn, isTrue);
  });

  test('an associate after the owner: billing and clinic changes wait for an '
      'account whose role may write them', () async {
    // The owner bills a patient and renames the clinic, then signs out while
    // the phone is offline, so none of it could be sent.
    await env.repos.clinics.updateClinic(
      testCtx,
      testClinic().copyWith(name: 'Smile Dental Studio'),
    );
    await env.repos.billing.saveDraft(
      testCtx,
      Invoice(
        id: 'inv-1',
        clinicId: testClinicId,
        patientId: testPatientId,
        number: '',
        documentType: InvoiceDocumentType.receipt,
        issuedAt: now,
        lines: const [
          InvoiceLine(
            id: 'line-1',
            description: 'Scaling',
            unitPrice: Money.rupees(1500),
            gstClass: GstClass.exemptHealthcare,
            sacHsnCode: '999312',
          ),
        ],
        issuedBy: testDentistId,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await env.repos.billing.recordPayment(
      testCtx,
      Payment(
        id: 'pay-1',
        clinicId: testClinicId,
        patientId: testPatientId,
        amount: const Money.rupees(1500),
        method: PaymentMethod.cash,
        receivedAt: now,
        receivedBy: testDentistId,
        createdAt: now,
      ),
    );
    env.container
        .read(syncSchedulerProvider)!
        .onConnectivityChanged(online: false);
    await env.container.read(signOutProvider)();
    expect(writes(), isEmpty);

    // The associate takes the phone over.
    final asAssociate = await signInAndLink('asha@example.com', associateUser);
    expect(asAssociate.link!.memberId, associateId, reason: asAssociate.error);
    await env.container.read(syncNowProvider)();
    final engine = env.container.read(syncEngineProvider);
    expect(
      engine.current.status,
      SyncStatus.idle,
      reason: engine.current.error,
    );
    expect(engine.current.accessLost, isFalse);
    expect(await env.repos.outbox.heldCount(testClinicId), 0);
    expect(await env.repos.outbox.pendingCount(testClinicId), 0);
    // A provider with no listener is paused, so the shell's view is held.
    final shell = env.container.listen(syncRoleHoldsProvider, (_, _) {});
    addTearDown(shell.close);
    final holds = await env.container.read(syncRoleHoldsProvider.future);
    expect(
      [for (final h in holds) MobileStrings.changesWaitingForRole(h)],
      [
        '3 billing changes are waiting for an owner or receptionist account',
        '1 clinic setup change is waiting for an owner account',
      ],
    );
    final banner = syncBannerSpec(
      engine.current,
      strings: AppStrings.en,
      now: now,
      roleHolds: holds,
    )!;
    expect(banner.kind, SyncBannerKind.awaitingRole);
    expect(
      banner.text,
      '3 billing changes are waiting for an owner or receptionist account',
    );
    expect(fake.rows('payments'), isEmpty);
    expect(fake.row('clinics', testClinicId)!['name'], 'Smile Dental');

    // The receptionist next: the billing goes, the clinic edit waits.
    await env.container.read(signOutProvider)();
    final asReceptionist = await signInAndLink(
      'priya@example.com',
      receptionistUser,
    );
    expect(asReceptionist.link!.memberId, receptionistId);
    await env.container.read(syncNowProvider)();
    expect(fake.rows('invoices'), hasLength(1));
    expect(fake.rows('payments'), hasLength(1));
    expect(fake.rows('ledger_entries'), isNotEmpty);
    expect(
      fake.callsTo('payments', method: 'POST').last.userId,
      receptionistUser,
    );
    expect(
      [
        for (final h in await env.repos.outbox.roleHolds(testClinicId))
          h.writers,
      ],
      [SyncWriters.owner],
    );

    // And the owner: the clinic edit goes too.
    await env.container.read(signOutProvider)();
    await signIn(env.container, fake);
    expect((await runLink(env.container)).link!.memberId, testDentistId);
    await env.container.read(syncNowProvider)();
    expect(await env.repos.outbox.roleHolds(testClinicId), isEmpty);
    expect(await env.repos.outbox.pendingCount(testClinicId), 0);
    expect(fake.row('clinics', testClinicId)!['name'], 'Smile Dental Studio');
  });
}
