import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/local_store_wipe.dart';
import 'package:ampdent_mobile/core/session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// Who a phone acts as is decided on that phone (`sync_state`), never by
/// another phone of the clinic through the synced settings table.
///
/// The legacy setting is written straight into the table here rather than
/// pulled through the fake server: the fakes stamp server rows from a clock
/// behind the real time on local rows, so a real pull would keep the local
/// row and hide the bug these tests are about.
void main() {
  const assistantId = 'member-assistant';
  late AppTestEnv env;
  late DriftSyncStateRepository syncState;

  setUp(() async {
    env = await AppTestEnv.open();
    syncState = DriftSyncStateRepository(env.db);
    await syncState.write(SyncStateKeys.deviceId, testDeviceId);
    final t = DateTime.utc(2026, 9, 2);
    await env.repos.clinics.upsertMember(
      testCtx,
      ClinicMember(
        id: assistantId,
        clinicId: testClinicId,
        displayName: 'Priya',
        role: ClinicRole.receptionist,
        phone: '+919000000004',
        createdAt: t,
        updatedAt: t,
      ),
    );
  });
  tearDown(() => env.close());

  /// The legacy `session.activeMemberId` setting as a pull from another
  /// phone leaves it: no audit event, no outbox row.
  Future<void> pulledLegacyChoice(String memberId) => env.db
      .into(env.db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          clinicId: testClinicId,
          settingKey: AppSettingKeys.activeMemberId,
          valueJson: encodeStringSetting(memberId),
          updatedAt: DateTime.now().toUtc(),
        ),
      );

  /// The same setting as an older build on this phone wrote it: through
  /// the audited writer, so this phone's audit log names this device.
  Future<void> ownLegacyChoice(String memberId) => env.repos.clinics.setSetting(
    testCtx,
    AppSettingKeys.activeMemberId,
    encodeStringSetting(memberId),
  );

  Future<void> link(String memberId) async {
    await syncState.write(SyncStateKeys.linkedClinicId, testClinicId);
    await syncState.write(SyncStateKeys.linkedMemberId, memberId);
  }

  test(
    "another phone's choice does not change who this phone acts as",
    () async {
      await env.container
          .read(appSessionProvider.notifier)
          .activate(clinicId: testClinicId, memberId: testDentistId);
      await link(testDentistId);
      // The assistant's phone activated: an older build pushed its choice.
      await pulledLegacyChoice(assistantId);
      expect((await bootstrapSession(env.db)).memberId, testDentistId);
    },
  );

  test('activation writes no setting and is audited on this device', () async {
    final outboxBefore = await env.repos.outbox.pendingCount(testClinicId);
    await env.container
        .read(appSessionProvider.notifier)
        .activate(clinicId: testClinicId, memberId: testDentistId);
    expect(await syncState.read(AppStateKeys.activeMemberId), testDentistId);
    for (final key in [
      AppSettingKeys.activeMemberId,
      AppSettingKeys.deviceId,
    ]) {
      expect(await env.repos.clinics.getSetting(testClinicId, key), isNull);
    }
    expect(await env.repos.outbox.pendingCount(testClinicId), outboxBefore);
    final login = (await env.repos.audit.forEntity(
      testClinicId,
      'ClinicMember',
      testDentistId,
    )).where((e) => e.action == AuditAction.login).single;
    expect(login.before, isNull);
    expect(login.deviceId, testDeviceId);
  });

  test('switching the member stays on this device and is audited', () async {
    final outboxBefore = await env.repos.outbox.pendingCount(testClinicId);
    await env.container
        .read(appSessionProvider.notifier)
        .switchMember(memberId: assistantId);
    expect(env.container.read(appSessionProvider).memberId, assistantId);
    expect(await syncState.read(AppStateKeys.activeMemberId), assistantId);
    expect(
      await env.repos.clinics.getSetting(
        testClinicId,
        AppSettingKeys.activeMemberId,
      ),
      isNull,
    );
    expect(await env.repos.outbox.pendingCount(testClinicId), outboxBefore);
    final login = (await env.repos.audit.forEntity(
      testClinicId,
      'ClinicMember',
      assistantId,
    )).where((e) => e.action == AuditAction.login).single;
    expect(login.actorId, assistantId);
    expect(login.before, {'memberId': testDentistId});
    expect(login.after, {'memberId': assistantId});
    expect((await bootstrapSession(env.db)).memberId, assistantId);
  });

  test(
    "this phone's own choice under an older build is carried over",
    () async {
      await ownLegacyChoice(assistantId);
      expect((await bootstrapSession(env.db)).memberId, assistantId);
      expect(await syncState.read(AppStateKeys.activeMemberId), assistantId);
      // Carried over once: another phone's later value changes nothing.
      await pulledLegacyChoice(testDentistId);
      expect((await bootstrapSession(env.db)).memberId, assistantId);
    },
  );

  test('a linked phone keeps its own earlier choice over its linked '
      'member', () async {
    await link(testDentistId);
    await ownLegacyChoice(assistantId);
    // A pull then overwrote the setting with another phone's choice.
    await pulledLegacyChoice(testDentistId);
    expect((await bootstrapSession(env.db)).memberId, assistantId);
  });

  test(
    "another phone's value is never taken; the linked member acts",
    () async {
      await link(assistantId);
      await pulledLegacyChoice(testDentistId);
      expect((await bootstrapSession(env.db)).memberId, assistantId);
      expect(await syncState.read(AppStateKeys.activeMemberId), isNull);
    },
  );

  test(
    'an unlinked phone with no choice of its own acts as the owner',
    () async {
      await pulledLegacyChoice(assistantId);
      expect((await bootstrapSession(env.db)).memberId, testDentistId);
    },
  );

  test('a carried-over choice that goes stale falls back to the linked '
      'member, never to the old setting', () async {
    await link(testDentistId);
    await ownLegacyChoice(assistantId);
    expect((await bootstrapSession(env.db)).memberId, assistantId);
    final t = DateTime.utc(2026, 9, 3);
    await env.repos.clinics.upsertMember(
      testCtx,
      ClinicMember(
        id: 'member-leaver',
        clinicId: testClinicId,
        displayName: 'Kiran',
        role: ClinicRole.assistant,
        phone: '+919000000005',
        createdAt: t,
        updatedAt: t,
      ),
    );
    await env.container
        .read(appSessionProvider.notifier)
        .switchMember(memberId: 'member-leaver');
    await env.repos.clinics.deactivateMember(
      testCtx,
      'member-leaver',
      reason: 'left',
    );
    expect((await bootstrapSession(env.db)).memberId, testDentistId);
  });

  test('a member who left is replaced by the owner dentist', () async {
    await syncState.write(AppStateKeys.activeMemberId, assistantId);
    await env.repos.clinics.deactivateMember(
      testCtx,
      assistantId,
      reason: 'left',
    );
    expect((await bootstrapSession(env.db)).memberId, testDentistId);
  });

  test('launch queues nothing for the server', () async {
    final before = await env.repos.outbox.pendingCount(testClinicId);
    await bootstrapSession(env.db);
    expect(await env.repos.outbox.pendingCount(testClinicId), before);
  });

  test('discarding the local store forgets the acting member and keeps the '
      'device id', () async {
    await syncState.write(AppStateKeys.activeMemberId, assistantId);
    await wipeLocalStore(env.db);
    expect(await syncState.read(AppStateKeys.activeMemberId), isNull);
    expect(await syncState.read(SyncStateKeys.deviceId), testDeviceId);
  });
}
