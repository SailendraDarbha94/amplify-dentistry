import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_helpers.dart';

/// The engine sends nothing under an account other than the one the clinic
/// link was made for (`SupabaseSyncEngine.sessionUserId`).
void main() {
  late SyncTestEnv s;

  setUp(() async {
    s = await SyncTestEnv.open();
    await s.state.write(SyncStateKeys.linkedUserId, 'user-1');
  });
  tearDown(() => s.close());

  SupabaseSyncEngine engine(String? Function() user, {int batchSize = 200}) =>
      SupabaseSyncEngine(
        client: s.client,
        db: s.db,
        clinicId: clinicId,
        accessTokenProvider: () async => 'test-access-token',
        pushBatchSize: batchSize,
        sessionUserId: user,
        sleep: (_) async {},
      );

  test('another account signed in: nothing is pushed or pulled', () async {
    final pending = await s.repos.outbox.pendingCount(clinicId);
    expect(pending, greaterThan(0));
    final e = engine(() => 'user-2');
    await e.syncNow();
    expect(e.current.status, SyncStatus.error);
    expect(e.current.error, contains('another account'));
    expect(s.fake.requests, isEmpty);
    expect(await s.repos.outbox.pendingCount(clinicId), pending);
  });

  test('signed out: nothing is sent', () async {
    final e = engine(() => null);
    await e.pushPending();
    expect(s.fake.requests, isEmpty);
  });

  test('a sign-out during a push stops it before the next request, with '
      'nothing quarantined', () async {
    for (var i = 2; i <= 5; i++) {
      await s.repos.patients.upsert(
        ctx,
        patient(id: 'patient-$i', number: 'P-0000$i', phone: '900000001$i'),
      );
    }
    var checks = 0;
    // The account is there for the first two requests, then signed out.
    final e = engine(() => ++checks <= 2 ? 'user-1' : null, batchSize: 1);
    await e.pushPending();
    expect(e.current.status, SyncStatus.offline);
    final posts = s.fake.requests.where((r) => r.method == 'POST').length;
    expect(posts, lessThanOrEqualTo(2));
    expect(await s.repos.outbox.heldCount(clinicId), 0);
    expect(await s.repos.outbox.pendingCount(clinicId), greaterThan(0));
  });

  test('a sign-out between retries sends no further attempt', () async {
    s.fake.failNext.add(503);
    var signedIn = true;
    final e = SupabaseSyncEngine(
      client: s.client,
      db: s.db,
      clinicId: clinicId,
      accessTokenProvider: () async => 'test-access-token',
      sessionUserId: () => signedIn ? 'user-1' : null,
      // The account signs out while the pusher waits to retry.
      sleep: (_) async => signedIn = false,
    );
    await e.pushPending();
    expect(e.current.status, SyncStatus.offline);
    expect(s.fake.requests.where((r) => r.method == 'POST'), hasLength(1));
    expect(await s.repos.outbox.heldCount(clinicId), 0);
    expect(await s.repos.outbox.pendingCount(clinicId), greaterThan(0));
  });

  test('a refusal that arrives after the account changed is not '
      'quarantined', () async {
    s.fake.rejectRows[patientId] = 403;
    // Another account signs in while the patients upsert is answered.
    final e = engine(
      () => s.fake.requestsFor('patients', method: 'POST').isEmpty
          ? 'user-1'
          : 'user-2',
    );
    await e.pushPending();
    expect(e.current.status, SyncStatus.offline);
    expect(await s.repos.outbox.heldCount(clinicId), 0);
    expect(s.fake.requestsFor('patients', method: 'POST'), hasLength(1));
  });

  test('a link from an older build still stops on an account change '
      'within a run', () async {
    await s.state.write(SyncStateKeys.linkedUserId, null);
    for (var i = 2; i <= 3; i++) {
      await s.repos.patients.upsert(
        ctx,
        patient(id: 'patient-$i', number: 'P-0000$i', phone: '900000002$i'),
      );
    }
    var checks = 0;
    final e = engine(() => ++checks <= 2 ? 'user-1' : 'user-2', batchSize: 1);
    await e.pushPending();
    expect(e.current.status, SyncStatus.offline);
    expect(await s.repos.outbox.heldCount(clinicId), 0);
  });

  test('the link account signed in: pushes as usual', () async {
    final e = engine(() => 'user-1');
    await e.syncNow();
    expect(e.current.status, SyncStatus.idle, reason: e.current.error);
    expect(await s.repos.outbox.pendingCount(clinicId), 0);
  });
}
