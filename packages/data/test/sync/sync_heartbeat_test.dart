import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_helpers.dart';

void main() {
  late SyncTestEnv s;
  late DateTime now;

  setUp(() async {
    s = await SyncTestEnv.open();
    now = DateTime.utc(2026, 11, 3, 9);
  });
  tearDown(() => s.close());

  const info = DeviceInfo(appVersion: '1.2.0+45', platform: DevicePlatform.ios);

  SupabaseSyncEngine engine({DeviceInfo? deviceInfo = info}) =>
      SupabaseSyncEngine(
        client: s.client,
        db: s.db,
        clinicId: clinicId,
        accessTokenProvider: () async => s.token,
        clock: () => now,
        deviceInfo: deviceInfo,
        backoff: const BackoffPolicy(maxAttempts: 3),
        sleep: (d) async => s.sleeps.add(d),
      );

  const rpc = 'rpc/register_device';

  group('device heartbeat', () {
    test('calls register_device once per 15 minutes on push', () async {
      final e = engine();
      await e.pushPending();
      await e.pushPending();
      final reqs = s.fake.requestsFor(rpc);
      expect(reqs, hasLength(1));
      expect(reqs.single.method, 'POST');
      // The server records the signed-in account and its own clock, and
      // keeps the primary flag (no p_is_primary).
      expect(reqs.single.rows.single, {
        'p_id': await s.state.ensureDeviceId(),
        'p_clinic': clinicId,
        'p_platform': 'ios',
        'p_app_version': '1.2.0+45',
      });
      expect(s.fake.requestsFor('devices'), isEmpty, reason: 'no table write');
      expect(e.heartbeats, 1);
      expect(await s.state.readInstant(SyncStateKeys.lastHeartbeatAt), now);
      final seen = s.fake.rows('devices').single['last_seen_at'];

      now = now.add(const Duration(minutes: 14));
      await e.pushPending();
      expect(s.fake.requestsFor(rpc), hasLength(1));
      now = now.add(const Duration(minutes: 2));
      await e.pushPending();
      expect(s.fake.requestsFor(rpc), hasLength(2));
      expect(s.fake.rows('devices'), hasLength(1));
      expect(
        '${s.fake.rows('devices').single['last_seen_at']}'.compareTo('$seen'),
        greaterThan(0),
      );
      await e.dispose();
    });

    test('the last heartbeat time survives a restart', () async {
      await engine().pushPending();
      now = now.add(const Duration(minutes: 5));
      await engine().pushPending();
      expect(s.fake.requestsFor(rpc), hasLength(1));
    });

    test('runs after the push, not while signed out or unlinked', () async {
      s.token = null;
      await engine().pushPending();
      expect(s.fake.requestsFor(rpc), isEmpty);
      s.token = 'test-access-token';
      s.fake.failNext.addAll([500, 500, 500]);
      final e = engine();
      await e.pushPending();
      expect(e.current.status, SyncStatus.offline);
      expect(s.fake.requestsFor(rpc), isEmpty);
    });

    test('a refused heartbeat never fails the push and waits an interval, '
        'not a push', () async {
      s.fake.rejectTables[rpc] = 403;
      final e = engine();
      await e.pushPending();
      expect(e.current.status, SyncStatus.idle);
      expect(e.heartbeats, 0);
      expect(await s.pendingCount(), 0);
      expect(s.fake.requestsFor(rpc), hasLength(1));
      // The next push within 15 minutes does not ask again.
      s.fake.rejectTables.clear();
      now = now.add(const Duration(minutes: 1));
      await s.repos.patients.upsert(ctx, patient(firstName: 'Again'));
      await e.pushPending();
      expect(s.fake.requestsFor(rpc), hasLength(1));
      expect(e.heartbeats, 0);
      // Nothing was recorded, so a restart tries at once.
      await engine().pushPending();
      expect(s.fake.requestsFor(rpc), hasLength(2));
      // And this engine tries again once the interval has passed.
      now = now.add(const Duration(minutes: 15));
      await e.pushPending();
      expect(e.heartbeats, 1);
      await e.dispose();
    });

    test(
      'a transient heartbeat failure is retried after the next push',
      () async {
        s.fake.rejectTables[rpc] = 503;
        final e = engine();
        await e.pushPending();
        expect(e.current.status, SyncStatus.idle);
        expect(e.heartbeats, 0);
        s.fake.rejectTables.clear();
        await s.repos.patients.upsert(ctx, patient(firstName: 'Again'));
        await e.pushPending();
        expect(e.heartbeats, 1);
        expect(s.fake.requestsFor(rpc), hasLength(2));
        await e.dispose();
      },
    );

    test('no device info, no heartbeat', () async {
      await engine(deviceInfo: null).pushPending();
      expect(s.fake.requestsFor(rpc), isEmpty);
    });

    test('DeviceInfo maps to the devices columns and compares by value', () {
      expect(info.toJson(), {'platform': 'ios', 'app_version': '1.2.0+45'});
      expect(
        info,
        const DeviceInfo(appVersion: '1.2.0+45', platform: DevicePlatform.ios),
      );
      const other = DeviceInfo(appVersion: '1', platform: DevicePlatform.other);
      expect(other.toJson()['platform'], 'other');
      expect(info.hashCode, isNot(other.hashCode));
      expect('$info', 'DeviceInfo(ios 1.2.0+45)');
    });
  });
}
