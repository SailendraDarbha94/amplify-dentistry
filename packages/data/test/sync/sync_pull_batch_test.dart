import 'package:ampdent_data/ampdent_data.dart';
// ignore: implementation_imports
import 'package:ampdent_data/src/db/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_helpers.dart';

/// A pull reads what it needs to know about a page once and asks for
/// several tables at a time. The outcome per row must not change.
void main() {
  late SyncTestEnv s;

  setUp(() async => s = await SyncTestEnv.open(withPatient: false));
  tearDown(() => s.close());

  Map<String, Object?> seed(String id, String number, String name) =>
      s.fake.seed(
        'patients',
        s.serverRow(
          'patients',
          patient(id: id, number: number, firstName: name).toInsertable(),
        ),
      );

  Future<String> nameOf(String id) async =>
      (await s.repos.patients.getById(id))!.firstName;

  test('one page mixes new, newer, older and unsent rows', () async {
    for (final id in ['edited', 'same', 'newer']) {
      await s.repos.patients.upsert(ctx, patient(id: id, number: 'P-$id'));
    }
    final engine = s.engine();
    await engine.pushPending();
    await s.repos.patients.upsert(
      ctx,
      patient(id: 'edited', number: 'P-edited', firstName: 'Mine'),
    );
    s.fake.row('patients', 'edited')!
      ..['first_name'] = 'Theirs'
      ..['updated_at'] = s.fake.nextTimestamp();
    s.fake.row('patients', 'same')!
      ..['first_name'] = 'Old'
      ..['updated_at'] = FakePostgrest.ts(DateTime.utc(2020));
    s.fake.row('patients', 'newer')!
      ..['first_name'] = 'Theirs'
      ..['updated_at'] = s.fake.nextTimestamp();
    seed('new-1', 'P-1', 'One');
    seed('new-2', 'P-2', 'Two');

    await engine.pullSince(DateTime.utc(2019));

    expect(await nameOf('edited'), 'Mine');
    expect(await nameOf('same'), isNot('Old'));
    expect(await nameOf('newer'), 'Theirs');
    expect(await nameOf('new-1'), 'One');
    expect(await nameOf('new-2'), 'Two');
    final report = engine.lastPullReport!.tables.firstWhere(
      (t) => t.table == 'patients',
    );
    expect(report.inserted, 2);
    expect(report.updated, 1);
    expect(report.keptPending, 1);
    expect(report.keptNewer, 1);
  });

  test('two patients who swapped numbers both arrive', () async {
    final a = seed('a', 'P-1', 'A');
    final b = seed('b', 'P-2', 'B');
    final engine = s.engine();
    await engine.pullSince(null);
    a
      ..['patient_number'] = 'P-2'
      ..['updated_at'] = s.fake.nextTimestamp();
    b
      ..['patient_number'] = 'P-1'
      ..['updated_at'] = s.fake.nextTimestamp();
    await engine.pullSince(null);
    expect(engine.current.status, SyncStatus.idle);
    expect((await s.repos.patients.getById('a'))!.patientNumber, 'P-2');
    expect((await s.repos.patients.getById('b'))!.patientNumber, 'P-1');
  });

  test('screens watching a table hear about pulled rows', () async {
    final seen = <int>[];
    final sub = s.repos.patients
        .watchRecent(clinicId, limit: 10)
        .listen((p) => seen.add(p.length));
    await pumpEventQueue();
    seed('a', 'P-1', 'A');
    await s.engine().pullSince(null);
    await pumpEventQueue();
    await sub.cancel();
    expect(seen, [0, 1]);
  });

  test('a refused table keeps the tables before it and leaves no request '
      'running', () async {
    s.fake.latency = const Duration(milliseconds: 5);
    final engine = s.engine();
    await engine.pullSince(null);
    seed('a', 'P-1', 'A');
    s.fake.requests.clear();
    // Answered in table order, so this one is applied after the patients.
    s.fake.refuseReads.add('appointments');
    await engine.pullSince(null);
    expect(s.fake.inFlight, 0);
    expect(engine.current.error, isNotNull);
    expect(await nameOf('a'), 'A');
    final reads = s.fake.requests.length;
    await pumpEventQueue();
    expect(s.fake.requests.length, reads);
    s.fake.refuseReads.clear();
    seed('b', 'P-2', 'B');
    await engine.pullSince(null);
    expect(engine.current.error, isNull);
    expect(await nameOf('b'), 'B');
  });
}
