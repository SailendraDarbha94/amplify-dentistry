import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/clinic_link.dart';
import 'package:ampdent_mobile/core/member_invites.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cloud_test_support.dart';

/// Another account signs in on a linked phone (packages/data/README.md,
/// "Linking a device"): the link is checked against that account before
/// anything syncs.
void main() {
  const priyaUser = 'user-priya';
  const priyaMember = 'member-priya';
  late FakeSupabase fake;
  late AppTestEnv env;

  setUp(() async {
    fake = FakeSupabase();
    env = await openCloudEnv(fake, withPatient: true);
    await signIn(env.container, fake);
    final linked = await linkAsOwner(env.container);
    expect(linked.phase, LinkPhase.linked, reason: linked.error);
    await env.container.read(signOutProvider)();
    // A change made while nobody is signed in waits for the next account,
    // and the fake refuses writes the way RLS does for a non-member.
    await env.repos.patients.upsert(
      testCtx,
      testPatient(
        id: 'patient-offline',
        patientNumber: await env.repos.clinics.nextPatientNumber(testCtx),
        phone: '+919811111113',
      ),
    );
    fake.rejectNonMemberWrites = true;
    fake.calls.clear();
  });
  tearDown(() => env.close());

  Future<Map<String, String?>> linkKeys() async {
    final state = DriftSyncStateRepository(env.db);
    return {
      for (final k in SyncStateKeys.linkKeys)
        if (k != SyncStateKeys.linkedAt) k: await state.read(k),
    };
  }

  /// Priya's membership on the server; [local] adds her member row here too.
  Future<void> addPriya({bool local = true}) async {
    final row = remoteStaff(priyaMember, testClinicId, displayName: 'Priya');
    if (local) await env.repos.clinics.upsertMember(testCtx, row);
    await seedRemoteMember(
      fake,
      clinic: testClinic(),
      member: row,
      userId: priyaUser,
    );
  }

  Future<ClinicLinkState> signInAsPriya() async {
    await signInAs(
      env.container,
      fake,
      email: 'priya@example.com',
      userId: priyaUser,
    );
    return runLink(env.container);
  }

  Future<List<AuditEvent>> loginEvents(String memberId) async => [
    for (final e in await env.repos.audit.forEntity(
      testClinicId,
      'ClinicMember',
      memberId,
    ))
      if (e.action == AuditAction.login) e,
  ];

  List<FakeCall> writes() => [
    for (final c in fake.calls)
      if (c.method == 'POST' && syncTablesByName.containsKey(c.path)) c,
  ];

  test(
    'same clinic: the phone switches to the new account, then relinks',
    () async {
      await addPriya();
      final state = await signInAsPriya();
      expect(state.phase, LinkPhase.linked, reason: state.error);
      expect(state.link!.memberId, priyaMember);
      expect(state.link!.userId, priyaUser);
      expect(state.link!.mode, ClinicLinkMode.pushedLocal);
      expect(await linkKeys(), {
        SyncStateKeys.linkedClinicId: testClinicId,
        SyncStateKeys.linkedMemberId: priyaMember,
        SyncStateKeys.linkedUserId: priyaUser,
        SyncStateKeys.linkMode: 'pushedLocal',
      });
      expect(env.container.read(appSessionProvider).memberId, priyaMember);
      final login = (await loginEvents(priyaMember)).single;
      expect(login.before, {'memberId': testDentistId});
      final change = (await env.repos.audit.forEntity(
        testClinicId,
        'ClinicLink',
        testClinicId,
      )).single;
      expect(change.before, {'userId': fake.userId, 'memberId': testDentistId});
      expect(change.after, {'userId': priyaUser, 'memberId': priyaMember});
      expect(env.container.read(syncEngineProvider), isA<SupabaseSyncEngine>());
      final listings = fake.callsTo('clinic_members', method: 'GET');
      expect(listings.single.query['user_id'], 'eq.$priyaUser');
      expect(listings.single.userId, priyaUser);
      expect(fake.callsTo('clinics', method: 'POST'), isEmpty);
      expect(
        fake.row('clinic_members', testDentistId)!['user_id'],
        fake.userId,
      );
    },
  );

  test('same clinic: the phone\'s devices row moves to the new account and '
      'stays primary', () async {
    // The owner's link registered this phone, the clinic's primary device.
    expect(fake.row('devices', testDeviceId)!['user_id'], fake.userId);
    expect(fake.row('devices', testDeviceId)!['is_primary'], isTrue);
    await addPriya();
    final state = await signInAsPriya();
    expect(state.phase, LinkPhase.linked, reason: state.error);

    // register_device (0013) takes the account from the token: the
    // receptionist's registration is accepted, not refused as an upsert of
    // another account's row was, and only the owner may move the flag.
    final (account, params) = fake.deviceRegistrations.last;
    expect(account, priyaUser);
    expect(params['p_id'], testDeviceId);
    expect(params['p_clinic'], testClinicId);
    expect(params.keys, isNot(contains('p_user_id')));
    expect(fake.rows('devices'), hasLength(1));
    final device = fake.row('devices', testDeviceId)!;
    expect(device['user_id'], priyaUser);
    expect(device['is_primary'], isTrue);
    // Registration and heartbeats never write the table directly.
    await env.container.read(syncNowProvider)();
    expect(fake.callsTo('devices', method: 'POST'), isEmpty);
    expect(fake.row('devices', testDeviceId)!['user_id'], priyaUser);
  });

  test(
    'same clinic, the new member only on the server: it is pulled first',
    () async {
      await addPriya(local: false);
      expect(await env.repos.clinics.getMember(priyaMember), isNull);
      final phases = <LinkPhase>[];
      final sub = env.container.listen(
        clinicLinkProvider,
        (_, next) => phases.add(next.phase),
      );
      addTearDown(sub.close);
      final state = await signInAsPriya();
      expect(state.phase, LinkPhase.linked, reason: state.error);
      expect(phases, contains(LinkPhase.pulling));
      expect(await env.repos.clinics.getMember(priyaMember), isNotNull);
      expect(env.container.read(appSessionProvider).memberId, priyaMember);
    },
  );

  test('a pull that fails mid-switch leaves the link as it was; the retry '
      'switches once', () async {
    await addPriya(local: false);
    // The pull's member query names the clinic; the listing names the user.
    fake.failWhere = (c) =>
        c.path == 'clinic_members' && c.query.containsKey('clinic_id')
        ? 502
        : null;
    final failed = await signInAsPriya();
    expect(failed.phase, LinkPhase.failed);
    expect((await linkKeys())[SyncStateKeys.linkedUserId], fake.userId);
    expect(env.container.read(appSessionProvider).memberId, testDentistId);
    expect(await loginEvents(priyaMember), isEmpty);
    expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());

    fake.failWhere = null;
    final state = await runLinkAgain(env.container);
    expect(state.phase, LinkPhase.linked, reason: state.error);
    expect(env.container.read(appSessionProvider).memberId, priyaMember);
    expect(await loginEvents(priyaMember), hasLength(1));
    expect((await linkKeys())[SyncStateKeys.linkedUserId], priyaUser);
  });

  test('an account of another clinic: nothing syncs and the clinic is '
      'never replaced', () async {
    await seedRemoteClinic(
      fake,
      clinic: remoteClinic('clinic-remote'),
      owner: remoteOwner('member-remote', 'clinic-remote'),
      ownerUserId: 'user-3',
    );
    fake.calls.clear();
    final before = await linkKeys();
    final pending = await env.repos.outbox.pendingCount(testClinicId);
    await signInAs(
      env.container,
      fake,
      email: 'other@example.com',
      userId: 'user-3',
    );
    final state = await runLink(env.container);
    expect(state.phase, LinkPhase.choosing);
    expect(state.conflict, LinkConflict.notAMember);
    expect(state.localClinicName, testClinic().name);
    expect(state.memberships.single.clinicId, 'clinic-remote');
    expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());
    expect(pending, greaterThan(0));
    await env.container.read(syncNowProvider)();
    expect(writes(), isEmpty);
    expect(await env.repos.outbox.pendingCount(testClinicId), pending);
    expect(await env.repos.outbox.heldCount(testClinicId), 0);

    // Replacing is refused here, whatever a screen offered.
    await env.container
        .read(clinicLinkProvider.notifier)
        .replaceLocalWith(state.memberships.single);
    expect(env.container.read(clinicLinkProvider).phase, LinkPhase.failed);
    expect(await env.repos.clinics.getClinic(testClinicId), isNotNull);
    expect(await env.repos.patients.getById(testPatientId), isNotNull);
    expect(await linkKeys(), before);
    expect(env.container.read(appSessionProvider).memberId, testDentistId);
  });

  test('an account with no clinic: nothing syncs', () async {
    await signInAs(
      env.container,
      fake,
      email: 'nobody@example.com',
      userId: 'user-4',
    );
    final state = await runLink(env.container);
    expect(state.phase, LinkPhase.choosing);
    expect(state.conflict, LinkConflict.notAMember);
    expect(state.memberships, isEmpty);
    expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());
    await env.container.read(syncNowProvider)();
    expect(writes(), isEmpty);
    expect(await env.repos.outbox.heldCount(testClinicId), 0);
    expect(await env.repos.outbox.pendingCount(testClinicId), greaterThan(0));
  });

  test('on a link from an older build, an account that could not be checked '
      'is never trusted: not by Retry, not after a restart', () async {
    await DriftSyncStateRepository(env.db)
        .write(SyncStateKeys.linkedUserId, null);
    await addPriya();
    fake.failWhere = (c) =>
        c.path == 'clinic_members' && c.query.containsKey('user_id')
        ? 502
        : null;
    expect((await signInAsPriya()).phase, LinkPhase.failed);
    expect((await runLinkAgain(env.container)).phase, LinkPhase.failed);
    // An app start (offline still) does not trust the link either.
    await env.container.read(clinicLinkProvider.notifier).run(appStart: true);
    expect(env.container.read(clinicLinkProvider).phase, LinkPhase.failed);
    expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());
    expect(env.container.read(appSessionProvider).memberId, testDentistId);
    // Once the check can run, the account takes the phone over.
    fake.failWhere = null;
    final state = await runLinkAgain(env.container);
    expect(state.phase, LinkPhase.linked, reason: state.error);
    expect(env.container.read(appSessionProvider).memberId, priyaMember);
    expect((await linkKeys())[SyncStateKeys.linkedUserId], priyaUser);
  });

  test(
    'an invite code given while a check is running gets a run of its own',
    () async {
      await signIn(env.container, fake);
      final controller = env.container.read(clinicLinkProvider.notifier);
      // The sign-in's run is in flight; a code arrives (an invite link).
      env.container
          .read(inviteClaimProvider.notifier)
          .setPendingCode('ABCD-EFGH');
      await controller.run();
      // The code was tried (this fake knows no such code, so it is refused
      // and stays in the field, as a refused code does).
      expect(
        fake.rpcCalls.where((c) => c.$1 == 'claim_member_invite'),
        hasLength(1),
      );
    },
  );

  test(
    'the same account signing in again keeps the link and the member',
    () async {
      await signIn(env.container, fake);
      final state = await runLink(env.container);
      expect(state.phase, LinkPhase.linked, reason: state.error);
      expect(state.link!.userId, fake.userId);
      expect(env.container.read(appSessionProvider).memberId, testDentistId);
      expect(await loginEvents(testDentistId), isEmpty);
      // A sign-in always checks the membership once.
      expect(fake.callsTo('clinic_members', method: 'GET'), hasLength(1));
    },
  );

  test(
    'a membership listing that fails after a sign-in keeps sync off',
    () async {
      await addPriya();
      fake.failWhere = (c) =>
          c.path == 'clinic_members' && c.query.containsKey('user_id')
          ? 502
          : null;
      final state = await signInAsPriya();
      expect(state.phase, LinkPhase.failed);
      expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());
      expect(env.container.read(appSessionProvider).memberId, testDentistId);
    },
  );

  test(
    'a link from an older build records the account after one check',
    () async {
      await DriftSyncStateRepository(env.db)
          .write(SyncStateKeys.linkedUserId, null);
      await signIn(env.container, fake);
      final state = await runLink(env.container);
      expect(state.phase, LinkPhase.linked, reason: state.error);
      expect((await linkKeys())[SyncStateKeys.linkedUserId], fake.userId);
      expect(env.container.read(appSessionProvider).memberId, testDentistId);
    },
  );

  test('at app start the link account links at once; a membership revoked '
      'on the server then stops the sync', () async {
    await signIn(env.container, fake);
    expect((await runLink(env.container)).phase, LinkPhase.linked);
    // The owner unlinks this account elsewhere (0012 unlink_member).
    fake.row('clinic_members', testDentistId)!['user_id'] = null;
    fake.calls.clear();
    // App start: no sign-in, so the link is kept from local state first.
    final controller = env.container.read(clinicLinkProvider.notifier);
    await controller.run();
    // The background check has listed the memberships by now or soon.
    for (var i = 0; i < 50; i++) {
      if (env.container.read(clinicLinkProvider).phase != LinkPhase.linked) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final state = env.container.read(clinicLinkProvider);
    expect(state.phase, LinkPhase.choosing);
    expect(state.conflict, LinkConflict.notAMember);
    expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());
  });

  test('sign-out sends what is waiting under the departing account', () async {
    await signIn(env.container, fake);
    expect((await runLink(env.container)).phase, LinkPhase.linked);
    await env.repos.patients.upsert(
      testCtx,
      testPatient(
        id: 'patient-new',
        patientNumber: await env.repos.clinics.nextPatientNumber(testCtx),
        phone: '+919811111112',
      ),
    );
    fake.calls.clear();
    await env.container.read(signOutProvider)();
    final sent = fake.callsTo('patients', method: 'POST');
    expect(sent, isNotEmpty);
    expect(sent.every((c) => c.userId == fake.userId), isTrue);
    expect(await env.repos.outbox.pendingCount(testClinicId), 0);
    expect(env.container.read(cloudAuthProvider).isSignedIn, isFalse);
  });
}

/// Runs the link flow again for the signed-in account, as the Retry, Link
/// now and invite-code buttons do.
Future<ClinicLinkState> runLinkAgain(ProviderContainer container) async {
  await container.read(clinicLinkProvider.notifier).run();
  return waitForLink(container);
}
