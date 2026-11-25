import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/clinic_link.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/core/remote_devices.dart';
import 'package:ampdent_mobile/core/session.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cloud_test_support.dart';

/// Mints a patient number on this phone and saves a patient with it, as
/// the patient form does; returns the number.
Future<String> addPatient(AppTestEnv env, ActorContext actor) async {
  final number = await env.repos.clinics.nextPatientNumber(actor);
  await env.repos.patients.upsert(
    actor,
    testPatient(id: newId(), patientNumber: number, phone: '+919811111111'),
  );
  return number;
}

/// The creating phone of the remote clinic in the adopt tests: a device
/// code (A1B2) unlike this phone's (DEVI).
const String creatorDeviceId = 'a1b2c3d4-0000-4000-8000-000000000001';

/// Drops what a phone never pushes from [fake] (seedRemoteClinic copies a
/// whole scratch database): audit events and numbering counters.
void keepOnlyPushedRows(FakeSupabase fake) {
  fake.tables['audit_events']?.clear();
  fake.tables['settings']?.removeWhere(
    (r) => '${r['setting_key']}'.startsWith('counter.'),
  );
}

/// Outbox rows queuing this phone's own `device.primary` write.
Future<List<OutboxEntry>> queuedPrimary(AppTestEnv env) async => [
  for (final o in await env.repos.outbox.pending(testClinicId))
    if (o.rowId == '$testClinicId:${SettingKeys.primaryDeviceId}') o,
];

/// The linker rules as the app applies them after sign-in.
void main() {
  late FakeSupabase fake;

  setUp(() => fake = FakeSupabase());

  test('local clinic, no remote membership: asks before creating the clinic on '
      'the server, then pushes and links once confirmed', () async {
    final env = await openCloudEnv(fake);
    addTearDown(env.close);
    await signIn(env.container, fake);
    final asked = await runLink(env.container);

    expect(asked.phase, LinkPhase.choosing, reason: asked.error);
    expect(asked.conflict, LinkConflict.createOnServer);
    expect(asked.localClinicName, 'Smile Dental');
    expect(asked.ownerName, 'Dr. A. Rao');
    // Nothing is sent or recorded until the account says yes.
    expect(restWrites(fake), isEmpty);
    expect(await DriftSyncStateRepository(env.db).linkedClinicId(), isNull);
    expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());

    await env.container.read(clinicLinkProvider.notifier).confirmCreate();
    final state = await waitForLink(env.container);
    expect(state.phase, LinkPhase.linked, reason: state.error);
    expect(state.link!.mode, ClinicLinkMode.pushedLocal);
    expect(state.link!.clinicId, testClinicId);
    expect(fake.row('clinics', testClinicId), isNotNull);
    final member = fake.row('clinic_members', testDentistId)!;
    expect(member['user_id'], fake.userId);
    expect(member['clinic_id'], testClinicId);
    // The device that created the clinic is its primary device.
    final device = fake.row('devices', testDeviceId)!;
    expect(device['clinic_id'], testClinicId);
    expect(device['is_primary'], isTrue);
    expect(device['platform'], devicePlatformName());
    // The link is recorded for the engine and the device id for sync.
    final syncState = DriftSyncStateRepository(env.db);
    expect(await syncState.linkedClinicId(), testClinicId);
    expect(await syncState.read(SyncStateKeys.deviceId), testDeviceId);
    // The engine now runs for real.
    expect(env.container.read(syncEngineProvider), isA<SupabaseSyncEngine>());
  });

  test(
    'the receptionist signing in first on the owner\'s phone is asked; '
    'signing out sends nothing, and the owner then creates the clinic',
    () async {
      // Dr. A. Rao set the phone up offline and never linked it.
      final env = await openCloudEnv(fake, withPatient: true);
      addTearDown(env.close);
      final controller = env.container.read(clinicLinkProvider.notifier);
      await signInAs(
        env.container,
        fake,
        email: 'reception@example.com',
        userId: 'user-r',
      );
      final asked = await runLink(env.container);
      expect(asked.phase, LinkPhase.choosing, reason: asked.error);
      expect(asked.conflict, LinkConflict.createOnServer);
      expect(asked.ownerName, 'Dr. A. Rao');
      await env.container.read(syncNowProvider)();
      expect(restWrites(fake), isEmpty);
      expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());

      await controller.keepLocalAndSignOut();
      expect(env.container.read(cloudAuthProvider).isSignedIn, isFalse);
      expect(env.container.read(clinicLinkProvider).phase, LinkPhase.idle);
      // A yes arriving after the sign-out does nothing.
      await controller.confirmCreate();
      expect(restWrites(fake), isEmpty);
      expect(fake.rows('clinics'), isEmpty);
      expect(fake.rows('clinic_members'), isEmpty);
      expect(await DriftSyncStateRepository(env.db).linkedClinicId(), isNull);
      expect(await env.repos.clinics.getClinic(testClinicId), isNotNull);
      expect(await env.repos.patients.getById(testPatientId), isNotNull);

      // The owner signs in: asked as well, and their yes creates the clinic
      // with their own account on the owner member.
      await signIn(env.container, fake);
      expect(
        (await runLink(env.container)).conflict,
        LinkConflict.createOnServer,
      );
      expect(restWrites(fake), isEmpty);
      await controller.confirmCreate();
      final state = await waitForLink(env.container);
      expect(state.phase, LinkPhase.linked, reason: state.error);
      expect(state.link!.userId, fake.userId);
      expect(
        fake.row('clinic_members', testDentistId)!['user_id'],
        fake.userId,
      );
      expect(restWrites(fake).map((c) => c.userId).toSet(), {
        fake.userId,
      }, reason: 'everything sent under the owner\'s account');
    },
  );

  test('a yes whose push failed is retried without asking again', () async {
    final env = await openCloudEnv(fake);
    addTearDown(env.close);
    await signIn(env.container, fake);
    expect(
      (await runLink(env.container)).conflict,
      LinkConflict.createOnServer,
    );
    fake.failWhere = (c) =>
        c.path == 'clinics' && c.method == 'POST' ? 403 : null;
    await env.container.read(clinicLinkProvider.notifier).confirmCreate();
    final failed = await waitForLink(env.container);
    expect(failed.phase, LinkPhase.failed);
    expect(failed.error, isNot(contains('Smile')), reason: 'no row contents');

    // Retry, Link now or the app coming back to the foreground.
    fake.failWhere = null;
    final state = await runLink(env.container);
    expect(state.phase, LinkPhase.linked, reason: state.error);
    expect(fake.row('clinics', testClinicId), isNotNull);
    expect(fake.row('clinic_members', testDentistId)!['user_id'], fake.userId);
  });

  test(
    'remote membership, empty device: adopts, pulls, skips onboarding',
    () async {
      await seedRemoteClinic(
        fake,
        clinic: remoteClinic(testClinicId, name: 'Smile Dental'),
        owner: remoteOwner(testDentistId, testClinicId),
        patients: 2,
        deviceId: creatorDeviceId,
      );
      keepOnlyPushedRows(fake);
      final env = await openCloudEnv(fake, withClinic: false);
      addTearDown(env.close);
      expect(env.container.read(appSessionProvider).hasClinic, isFalse);

      await signIn(env.container, fake);
      final state = await runLink(env.container);

      expect(state.phase, LinkPhase.linked, reason: state.error);
      expect(state.link!.mode, ClinicLinkMode.adoptedRemote);
      final session = env.container.read(appSessionProvider);
      expect(session.clinicId, testClinicId);
      expect(session.memberId, testDentistId);
      final clinic = await env.repos.clinics.getClinic(testClinicId);
      expect(clinic?.name, 'Smile Dental');
      expect(await env.repos.clinics.members(testClinicId), hasLength(1));
      // Another device created the clinic, so this one is not primary.
      expect(fake.row('devices', testDeviceId)!['is_primary'], isFalse);
      expect(state.pulledRows, greaterThan(0));

      // Its first patient gets a device-coded number next to the pulled
      // P-00001 and P-00002, and the creator stays primary.
      expect(await addPatient(env, session.actor), 'P-DEVI-00001');
      expect(
        await env.repos.clinics.primaryDeviceId(testClinicId),
        creatorDeviceId,
      );
      expect(await queuedPrimary(env), isEmpty);
    },
  );

  test('adopting a clinic whose primary setting never reached the server: '
      'the phone never takes the role', () async {
    await seedRemoteClinic(
      fake,
      clinic: remoteClinic(testClinicId, name: 'Smile Dental'),
      owner: remoteOwner(testDentistId, testClinicId),
      patients: 2,
      deviceId: creatorDeviceId,
    );
    keepOnlyPushedRows(fake);
    // An older build on the creating phone only seeded the defaults.
    fake.tables['settings']!.clear();
    final env = await openCloudEnv(fake, withClinic: false);
    addTearDown(env.close);
    await signIn(env.container, fake);
    final state = await runLink(env.container);
    expect(state.phase, LinkPhase.linked, reason: state.error);

    final actor = env.container.read(appSessionProvider).actor;
    expect(await addPatient(env, actor), 'P-DEVI-00001');
    expect(await addPatient(env, actor), 'P-DEVI-00002');
    expect(await env.repos.clinics.primaryDeviceId(testClinicId), isNull);
    expect(await queuedPrimary(env), isEmpty);
    expect(fake.row('devices', testDeviceId)!['is_primary'], isFalse);
  });

  test(
    'an adopt whose first pull failed part way resumes as an adopt',
    () async {
      await seedRemoteClinic(
        fake,
        clinic: remoteClinic(testClinicId, name: 'Smile Dental'),
        owner: remoteOwner(testDentistId, testClinicId),
        patients: 2,
        deviceId: creatorDeviceId,
      );
      keepOnlyPushedRows(fake);
      fake.failWhere = (c) => c.path == 'patients' ? 503 : null;
      final env = await openCloudEnv(fake, withClinic: false);
      addTearDown(env.close);
      await signIn(env.container, fake);
      final failed = await runLink(env.container);
      expect(failed.phase, LinkPhase.failed);
      // The clinic row arrived before the failure; the session is not active.
      expect(await env.repos.clinics.getClinic(testClinicId), isNotNull);
      expect(env.container.read(appSessionProvider).hasClinic, isFalse);

      fake.failWhere = null;
      await env.container.read(clinicLinkProvider.notifier).run();
      final state = await waitForLink(env.container);
      expect(state.phase, LinkPhase.linked, reason: state.error);
      expect(state.link!.mode, ClinicLinkMode.adoptedRemote);
      expect(env.container.read(appSessionProvider).memberId, testDentistId);
      expect(await env.repos.patients.watchCount(testClinicId).first, 2);
      // Nothing was pushed as if this phone had created the clinic.
      expect(fake.callsTo('clinics', method: 'POST'), isEmpty);
    },
  );

  test('an interrupted adopt is not completed for an account of another '
      'clinic', () async {
    await seedRemoteClinic(
      fake,
      clinic: remoteClinic(testClinicId, name: 'Smile Dental'),
      owner: remoteOwner(testDentistId, testClinicId),
      patients: 2,
      deviceId: creatorDeviceId,
    );
    keepOnlyPushedRows(fake);
    fake.failWhere = (c) => c.path == 'patients' ? 503 : null;
    final env = await openCloudEnv(fake, withClinic: false);
    addTearDown(env.close);
    await signIn(env.container, fake);
    expect((await runLink(env.container)).phase, LinkPhase.failed);
    // Another account signs in at the gate before the adopt completes.
    fake.failWhere = null;
    await env.container.read(cloudAuthProvider.notifier).signOut();
    await signInAs(
      env.container,
      fake,
      email: 'other@example.com',
      userId: 'user-3',
    );
    final state = await runLink(env.container);
    expect(state.phase, LinkPhase.choosing);
    expect(state.conflict, LinkConflict.notAMember);
    expect(env.container.read(appSessionProvider).hasClinic, isFalse);
    expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());
  });

  test('membership in another clinic than the local one: asks', () async {
    await seedRemoteClinic(
      fake,
      clinic: remoteClinic('clinic-remote'),
      owner: remoteOwner('member-remote', 'clinic-remote'),
    );
    final store = await Directory.systemTemp.createTemp('ampdent-store-');
    addTearDown(() => store.delete(recursive: true));
    File touch(String relative) =>
        File('${store.path}/$relative')..createSync(recursive: true);
    final photo = touch(
      'clinics/$testClinicId/patients/$testPatientId/images/i1.jpg',
    );
    final database = touch('ampdent.db.sqlite');
    final adopted = touch('clinics/clinic-remote/patients/p1/images/r.jpg');
    final env = await openCloudEnv(
      fake,
      withPatient: true,
      overrides: [
        appStoreDirectoryProvider.overrideWithValue(() async => store),
      ],
    );
    addTearDown(env.close);
    await signIn(env.container, fake);
    final asked = await runLink(env.container);

    expect(asked.phase, LinkPhase.choosing);
    expect(asked.hasLocalClinic, isTrue);
    expect(asked.memberships.single.clinicId, 'clinic-remote');
    expect(fake.rows('clinics'), hasLength(1), reason: 'nothing pushed');
    expect(env.container.read(syncEngineProvider), isA<NoopSyncEngine>());

    // Replace: the local store is discarded and the remote clinic adopted.
    await env.container
        .read(clinicLinkProvider.notifier)
        .replaceLocalWith(asked.memberships.single);
    final state = await waitForLink(env.container);
    expect(state.phase, LinkPhase.linked, reason: state.error);
    final session = env.container.read(appSessionProvider);
    expect(session.clinicId, 'clinic-remote');
    expect(session.memberId, 'member-remote');
    expect(await listLocalClinics(env.db), hasLength(1));
    expect(await env.repos.clinics.getClinic(testClinicId), isNull);
    expect(await env.repos.patients.getById(testPatientId), isNull);
    // The discarded clinic's files went with its rows; the store and the
    // adopted clinic's folder did not.
    expect(photo.existsSync(), isFalse);
    expect(
      Directory('${store.path}/clinics/$testClinicId').existsSync(),
      isFalse,
    );
    expect(database.existsSync(), isTrue);
    expect(adopted.existsSync(), isTrue);
    // The global catalogue is re-seeded after the wipe.
    expect(
      await env.repos.catalog.byCode('clinic-remote', 'SCALING-ADULT'),
      isNotNull,
    );
  });

  test('conflict: keep the local clinic signs out and links nothing', () async {
    await seedRemoteClinic(
      fake,
      clinic: remoteClinic('clinic-remote'),
      owner: remoteOwner('member-remote', 'clinic-remote'),
    );
    final env = await openCloudEnv(fake);
    addTearDown(env.close);
    await signIn(env.container, fake);
    expect((await runLink(env.container)).phase, LinkPhase.choosing);

    await env.container.read(clinicLinkProvider.notifier).keepLocalAndSignOut();
    expect(env.container.read(cloudAuthProvider).isSignedIn, isFalse);
    expect(env.container.read(clinicLinkProvider).phase, LinkPhase.idle);
    expect(await DriftSyncStateRepository(env.db).linkedClinicId(), isNull);
    expect(await env.repos.clinics.getClinic(testClinicId), isNotNull);
  });

  test(
    'membership in the same clinic as the local one: links without pushing',
    () async {
      fake.seed('clinic_members', {
        'id': testDentistId,
        'clinic_id': testClinicId,
        'user_id': fake.userId,
        'role': 'ownerDentist',
        'display_name': 'Dr. A. Rao',
        'is_active': true,
      });
      final env = await openCloudEnv(fake);
      addTearDown(env.close);
      await signIn(env.container, fake);
      final state = await runLink(env.container);

      expect(state.phase, LinkPhase.linked, reason: state.error);
      expect(fake.callsTo('clinics', method: 'POST'), isEmpty);
      expect(fake.row('devices', testDeviceId), isNotNull);
    },
  );

  test('signed in with nothing anywhere: unlinked, onboarding then pushes '
      'without asking', () async {
    final env = await openCloudEnv(fake, withClinic: false);
    addTearDown(env.close);
    final conflicts = <LinkConflict>[];
    final sub = env.container.listen(
      clinicLinkProvider,
      (_, next) => conflicts.add(next.conflict),
    );
    addTearDown(sub.close);
    await signIn(env.container, fake);
    expect((await runLink(env.container)).phase, LinkPhase.unlinked);
    // The gate holds until the user explicitly chooses to create a
    // clinic: an account with no membership never lands in onboarding
    // by itself (a second clinic cannot be merged later).
    expect(env.container.read(signInGateProvider), isTrue);
    env.container.read(createClinicChoiceProvider.notifier).choose();
    expect(env.container.read(signInGateProvider), isFalse);

    // Onboarding creates the clinic; the controller then pushes it.
    await env.repos.clinics.createClinic(testCtx, testClinic());
    await env.repos.clinics.upsertMember(testCtx, testDentist());
    await env.container
        .read(appSessionProvider.notifier)
        .activate(clinicId: testClinicId, memberId: testDentistId);
    await env.container.read(clinicLinkProvider.notifier).afterOnboarding();
    final state = await waitForLink(env.container);
    expect(state.phase, LinkPhase.linked, reason: state.error);
    expect(fake.row('clinics', testClinicId), isNotNull);
    // The account that set the clinic up is its owner; it was not asked.
    expect(fake.row('clinic_members', testDentistId)!['user_id'], fake.userId);
    expect(conflicts, isNot(contains(LinkConflict.createOnServer)));
    // Linked: the choice is spent.
    expect(env.container.read(createClinicChoiceProvider), isFalse);
  });

  test(
    'a server failure is reported, never thrown, and can be retried',
    () async {
      final env = await openCloudEnv(fake);
      addTearDown(env.close);
      await signIn(env.container, fake);
      // 403, not 5xx: the PostgREST client retries 5xx with real delays.
      fake.failAllWith = 403;
      final failed = await runLink(env.container);
      expect(failed.phase, LinkPhase.failed);
      expect(failed.error, isNotNull);
      expect(failed.error, isNot(contains('Smile')), reason: 'no row contents');

      fake.failAllWith = null;
      final state = await linkAsOwner(env.container);
      expect(state.phase, LinkPhase.linked, reason: state.error);
    },
  );

  group('on screen', () {
    AppTestEnv? screenEnv;

    // Opened and closed outside the widget test's fake clock: drift's
    // teardown runs through zero timers that only fire in real time.
    setUp(() async {
      fake.otherAccounts['reception@example.com'] = (
        id: 'user-r',
        password: 'pw-user-r',
      );
      screenEnv = await openCloudEnv(fake);
    });
    tearDown(() async {
      await screenEnv?.close();
      screenEnv = null;
    });

    /// Signs in from Settings > Account, as on a phone set up offline.
    Future<void> signInFromAccount(
      WidgetTester tester,
      AppTestEnv env, {
      required String email,
      required String password,
    }) async {
      await env.pumpApp(tester);
      await env.go(tester, '/settings/account');
      await tester.tap(find.byKey(const ValueKey('account-sign-in')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('sign-in-email')),
        email,
      );
      await tester.enterText(
        find.byKey(const ValueKey('sign-in-password')),
        password,
      );
      await tester.tap(find.byKey(const ValueKey('sign-in-submit')));
      await settle(tester, frames: 20);
    }

    testWidgets('the question names the clinic, the account and the owner; '
        'signing out instead sends nothing', (tester) async {
      final env = screenEnv!;
      await signInFromAccount(
        tester,
        env,
        email: 'reception@example.com',
        password: 'pw-user-r',
      );
      expect(env.location, '/sign-in');
      expect(
        find.byKey(const ValueKey('link-create-on-server')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Create Smile Dental on the server with reception@example.com as '
          'Dr. A. Rao?',
        ),
        findsOneWidget,
      );
      expect(find.text('Create it as Dr. A. Rao'), findsOneWidget);
      expect(restWrites(fake), isEmpty);

      final signOut = find.byKey(const ValueKey('link-keep-local'));
      await tester.ensureVisible(signOut);
      await settle(tester);
      await tester.tap(signOut);
      await settle(tester, frames: 10);
      expect(env.container.read(cloudAuthProvider).isSignedIn, isFalse);
      expect(find.byKey(const ValueKey('sign-in-email')), findsOneWidget);
      expect(restWrites(fake), isEmpty);
      expect(fake.rows('clinics'), isEmpty);
    });

    testWidgets('the owner says yes: the clinic is created and the page goes '
        'back to the account', (tester) async {
      final env = screenEnv!;
      await signInFromAccount(
        tester,
        env,
        email: fake.email,
        password: fake.password,
      );
      expect(
        find.text(
          'Create Smile Dental on the server with ${fake.email} as '
          'Dr. A. Rao?',
        ),
        findsOneWidget,
      );
      final create = find.byKey(const ValueKey('link-confirm-create'));
      await tester.ensureVisible(create);
      await settle(tester);
      await tester.tap(create);
      await settle(tester, frames: 20);
      final link = env.container.read(clinicLinkProvider);
      expect(link.phase, LinkPhase.linked, reason: link.error);
      expect(
        fake.row('clinic_members', testDentistId)!['user_id'],
        fake.userId,
      );
      expect(env.location, '/settings/account');
    });
  });
}
