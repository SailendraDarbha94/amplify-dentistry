/// Shared helpers for the cloud tests: an [AppTestEnv] bound to a
/// [FakeSupabase], sign-in and link helpers, remote fixtures and a scan of
/// the local store for a secret.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/clinic_link.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/recall/patient_messenger.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_env.dart';
import 'fake_supabase.dart';

export '../helpers/test_env.dart';
export 'fake_supabase.dart';

/// Opens an [AppTestEnv] whose cloud is [fake]; the deep-link launcher is
/// replaced by one that records URIs in [launched]; [overrides] are
/// appended.
Future<AppTestEnv> openCloudEnv(
  FakeSupabase fake, {
  bool withClinic = true,
  bool withPatient = false,
  List<Uri>? launched,
  List<Override> overrides = const [],
}) => AppTestEnv.open(
  withClinic: withClinic,
  withPatient: withPatient,
  cloudClient: fake.client(),
  overrides: [
    if (launched != null)
      linkLauncherProvider.overrideWithValue((uri) async {
        launched.add(uri);
        return true;
      }),
    ...overrides,
  ],
);

/// Signs in with the fake's email and password.
Future<void> signIn(ProviderContainer container, FakeSupabase fake) => container
    .read(cloudAuthProvider.notifier)
    .signInWithPassword(email: fake.email, password: fake.password);

/// Signs in with another account of [fake] (added to
/// [FakeSupabase.otherAccounts] with [userId] and a password).
Future<void> signInAs(
  ProviderContainer container,
  FakeSupabase fake, {
  required String email,
  required String userId,
}) {
  fake.otherAccounts[email] = (id: userId, password: 'pw-$userId');
  return container
      .read(cloudAuthProvider.notifier)
      .signInWithPassword(email: email, password: 'pw-$userId');
}

/// Signs in from Settings > Account, as on a phone set up offline. The
/// sign-in page then lies over the account page, which stays built.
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
  await tester.enterText(find.byKey(const ValueKey('sign-in-email')), email);
  await tester.enterText(
    find.byKey(const ValueKey('sign-in-password')),
    password,
  );
  await tester.tap(find.byKey(const ValueKey('sign-in-submit')));
  await settle(tester, frames: 20);
}

/// Runs the link flow once (it completes, adopt pull included, before the
/// future resolves) and returns the resulting state. No timers: this also
/// runs inside `testWidgets`' fake async zone.
Future<ClinicLinkState> runLink(ProviderContainer container) async {
  await container.read(clinicLinkProvider.notifier).run();
  return waitForLink(container);
}

/// The link state after an awaited controller call.
Future<ClinicLinkState> waitForLink(ProviderContainer container) async {
  final state = container.read(clinicLinkProvider);
  if (state.isBusy) fail('link flow still busy: ${state.phase}');
  return state;
}

/// Links this phone's own clinic the way its owner does on the first
/// sign-in: the link flow asks before it creates the clinic on the server
/// ([LinkConflict.createOnServer]) and the owner says yes. Returns the state
/// after the push.
Future<ClinicLinkState> linkAsOwner(ProviderContainer container) async {
  final asked = await runLink(container);
  expect(asked.phase, LinkPhase.choosing, reason: asked.error);
  expect(asked.conflict, LinkConflict.createOnServer);
  await container.read(clinicLinkProvider.notifier).confirmCreate();
  return waitForLink(container);
}

/// REST writes the phone sent, RPCs aside: a push, a link or a device
/// registration.
List<FakeCall> restWrites(FakeSupabase fake) => [
  for (final c in fake.calls)
    if (c.method == 'POST' && !c.path.startsWith('rpc/')) c,
];

/// A clinic with [id] (fixtures for the server side).
Clinic remoteClinic(String id, {String name = 'Remote Dental'}) {
  final t = DateTime.utc(2026, 9, 1);
  return Clinic(
    id: id,
    name: name,
    city: 'Vijayawada',
    stateCode: '37',
    pincode: '520001',
    phone: '+919000000009',
    createdAt: t,
    updatedAt: t,
  );
}

/// An owner member of [clinicId].
ClinicMember remoteOwner(String id, String clinicId) {
  final t = DateTime.utc(2026, 9, 1);
  return ClinicMember(
    id: id,
    clinicId: clinicId,
    displayName: 'Dr. R. Remote',
    role: ClinicRole.ownerDentist,
    registrationNumber: 'B-99999',
    registrationCouncil: 'Andhra Pradesh State Dental Council',
    phone: '+919000000002',
    createdAt: t,
    updatedAt: t,
  );
}

/// Builds a scratch database holding [clinic], [owner], [staff] and
/// [patients] patients numbered there (written by the device [deviceId],
/// the clinic's primary) and copies it to [fake] with [owner] bound to
/// [ownerUserId] (default [fake.userId]); staff rows stay unbound, as rows
/// created on the owner's phone are.
Future<void> seedRemoteClinic(
  FakeSupabase fake, {
  required Clinic clinic,
  required ClinicMember owner,
  List<ClinicMember> staff = const [],
  int patients = 0,
  String? ownerUserId,
  String deviceId = 'device-other',
}) async {
  final scratch = AppDatabase.inMemory(seedOnOpen: false);
  try {
    final repos = DriftRepositories(scratch);
    final ctx = ActorContext(
      clinicId: clinic.id,
      actorId: owner.id,
      deviceId: deviceId,
    );
    await repos.clinics.createClinic(ctx, clinic);
    await repos.clinics.upsertMember(ctx, owner);
    for (final m in staff) {
      await repos.clinics.upsertMember(ctx, m);
    }
    for (var i = 1; i <= patients; i++) {
      final patient = testPatient(
        id: 'remote-patient-$i',
        patientNumber: await repos.clinics.nextPatientNumber(ctx),
        phone: '+91900000${i.toString().padLeft(4, '0')}',
      );
      await repos.patients.upsert(
        ctx,
        Patient.fromJson({...patient.toJson(), 'clinicId': clinic.id}),
      );
    }
    await fake.seedFromDatabase(
      scratch,
      memberUserIds: {owner.id: ownerUserId ?? fake.userId},
    );
  } finally {
    await scratch.close();
  }
}

/// Puts [member] of [clinic] on [fake]'s server bound to [userId], as the
/// sync would have pushed it (every column, through the row codec).
Future<void> seedRemoteMember(
  FakeSupabase fake, {
  required Clinic clinic,
  required ClinicMember member,
  required String userId,
}) async {
  final scratch = AppDatabase.inMemory(seedOnOpen: false);
  try {
    final repos = DriftRepositories(scratch);
    final ctx = ActorContext(
      clinicId: clinic.id,
      actorId: member.id,
      deviceId: 'device-other',
    );
    await repos.clinics.createClinic(ctx, clinic);
    await repos.clinics.upsertMember(ctx, member);
    final sync = syncTablesByName['clinic_members']!;
    final info = scratch.allTables.firstWhere(
      (t) => t.actualTableName == 'clinic_members',
    );
    final codec = SyncRowCodec(info, jsonTextColumns: sync.jsonTextColumns);
    final row =
        (await scratch.customSelect('SELECT * FROM clinic_members').get())
            .singleWhere((r) => r.data['id'] == member.id);
    fake.seed('clinic_members', {
      ...codec.toServer(row.data),
      'user_id': userId,
    });
  } finally {
    await scratch.close();
  }
}

/// A staff member (no account yet) of [clinicId].
ClinicMember remoteStaff(
  String id,
  String clinicId, {
  String displayName = 'Priya',
  ClinicRole role = ClinicRole.receptionist,
}) {
  final t = DateTime.utc(2026, 9, 2);
  return ClinicMember(
    id: id,
    clinicId: clinicId,
    displayName: displayName,
    role: role,
    phone: '+919000000004',
    createdAt: t,
    updatedAt: t,
  );
}

/// Copies the local rows of [table] in [db] to [fake] as PostgREST would
/// return them (one table; `seedFromDatabase` copies every table).
Future<void> seedTableFromDatabase(
  FakeSupabase fake,
  AppDatabase db,
  String table,
) async {
  final sync = syncTablesByName[table]!;
  final info = db.allTables.firstWhere((t) => t.actualTableName == table);
  final codec = SyncRowCodec(info, jsonTextColumns: sync.jsonTextColumns);
  final local = await db.customSelect('SELECT * FROM "$table"').get();
  for (final r in local) {
    fake.seed(table, codec.toServer(r.data));
  }
}

/// Every table and column of [db] that contains [secret].
Future<List<String>> findSecretInStore(AppDatabase db, String secret) async {
  final hits = <String>[];
  for (final table in db.allTables) {
    final name = table.actualTableName;
    final rows = await db.customSelect('SELECT * FROM "$name"').get();
    for (final row in rows) {
      for (final e in row.data.entries) {
        if ('${e.value}'.contains(secret)) hits.add('$name.${e.key}');
      }
    }
  }
  return hits;
}
