import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
// ignore: implementation_imports
import 'package:ampdent_data/src/db/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_helpers.dart';

/// What one phone changes must reach the others, also when two phones send at
/// the same moment and when a phone's clock is wrong.
void main() {
  late SyncTestEnv s;

  setUp(() async => s = await SyncTestEnv.open(withPatient: false));
  tearDown(() => s.close());

  Map<String, Object?> onServer(String id, {String? stampedAt}) => s.fake.seed(
    'patients',
    s.serverRow(
      'patients',
      patient(id: id, number: 'P-$id', firstName: id).toInsertable(),
    ),
    updatedAt: stampedAt,
  );

  Future<bool> here(String id) async =>
      await s.repos.patients.getById(id) != null;

  Future<SyncWatermark> mark() async => (await s.state.watermark('patients'))!;

  List<FakeRequest> asked() =>
      s.fake.requestsFor('patients', method: 'GET').toList();

  group('two phones send at once', () {
    // The server stamps a row when the request starts. Phone A's request
    // starts first and ends last, after this phone has pulled phone B's row.
    test('the row that shows up late is not missed', () async {
      final engine = s.engine();
      final early = s.fake.nextTimestamp();
      onServer('from-b');
      await engine.pullSince(null);
      final reached = await mark();

      onServer('from-a', stampedAt: early);
      await engine.pullSince(null);
      expect(await here('from-a'), isTrue);
      // Going back for it does not move the mark back.
      expect((await mark()).updatedAt, reached.updatedAt);
    });

    test('and rows that belong to it do not stop the sync', () async {
      final engine = s.engine();
      final early = s.fake.nextTimestamp();
      onServer('from-b');
      await engine.pullSince(null);
      onServer('from-a', stampedAt: early);
      s.fake.seed(
        'appointments',
        s.serverRow(
          'appointments',
          appointment(id: 'a-1').copyWith(patientId: 'from-a').toInsertable(),
        ),
      );
      await engine.pullSince(null);
      expect(engine.current.error, isNull);
      expect(await s.repos.appointments.getById('a-1'), isNotNull);
    });

    test('a page full of rows seen before is passed over', () async {
      final engine = s.engine(pageSize: 2);
      final early = s.fake.nextTimestamp();
      for (var i = 0; i < 5; i++) {
        onServer('p$i');
      }
      await engine.pullSince(null);
      onServer('late', stampedAt: early);
      onServer('new');
      await engine.pullSince(null);
      expect(await here('late'), isTrue);
      expect(await here('new'), isTrue);
    });
  });

  test('a quiet minute later a pull asks only for what is new', () async {
    var now = DateTime.utc(2026, 10, 20, 12);
    s.clock = () => now;
    final engine = s.engine();
    onServer('one');
    await engine.pullSince(null);
    expect((await mark()).settled, isFalse);

    now = now.add(const Duration(seconds: 59));
    await engine.pullSince(null);
    expect((await mark()).settled, isFalse);

    now = now.add(const Duration(seconds: 1));
    await engine.pullSince(null);
    expect((await mark()).settled, isTrue);

    await engine.pullSince(null);
    expect(engine.lastPullReport!.fetched, 0);
    expect(asked().last.query['or'], contains((await mark()).updatedAt));

    // The next row starts it over.
    onServer('two');
    await engine.pullSince(null);
    expect((await mark()).settled, isFalse);
  });

  test('a mark stored by an older build settles like any other', () async {
    var now = DateTime.utc(2026, 10, 20, 12);
    s.clock = () => now;
    final engine = s.engine();
    final row = onServer('one');
    await engine.pullSince(null);
    await s.state.setWatermark(
      'patients',
      SyncWatermark('${row['updated_at']}', lastKey: 'one'),
    );
    await engine.pullSince(null);
    expect((await mark()).settled, isFalse);
    now = now.add(const Duration(seconds: 60));
    await engine.pullSince(null);
    expect((await mark()).settled, isTrue);
  });

  test('rows looked at again are not written again', () async {
    final engine = s.engine();
    // Real server times are finer than the milliseconds a phone keeps.
    onServer('one', stampedAt: '2026-10-20T08:00:00.000456+00:00');
    await engine.pullSince(null);
    await engine.pullSince(null);
    final report = engine.lastPullReport!.tables.firstWhere(
      (t) => t.table == 'patients',
    );
    expect(report.fetched, 1);
    expect(report.updated, 0);
  });

  group('a phone whose clock runs a day ahead', () {
    late SupabaseSyncEngine engine;
    // The fake server's day is 20 October.
    final ahead = DateTime.utc(2026, 10, 21, 8);

    setUp(() async {
      engine = s.engine();
      await engine.syncNow();
      await s.repos.patients.upsert(ctx, patient().copyWith(updatedAt: ahead));
      await engine.syncNow();
    });

    void changedElsewhere() => s.fake.row('patients', patientId)!
      ..['first_name'] = 'Changed'
      ..['updated_at'] = s.fake.nextTimestamp();

    test('still gets what another phone changed', () async {
      changedElsewhere();
      await engine.syncNow();
      final p = (await s.repos.patients.getById(patientId))!;
      expect(p.firstName, 'Changed');
    });

    test('and does not undo it with its own next change', () async {
      changedElsewhere();
      await engine.syncNow();
      final p = (await s.repos.patients.getById(patientId))!;
      await s.repos.patients.upsert(
        ctx,
        p.copyWith(lastName: 'Rao', updatedAt: ahead),
      );
      await engine.syncNow();
      final server = s.fake.row('patients', patientId)!;
      expect(server['first_name'], 'Changed');
      expect(server['last_name'], 'Rao');
    });

    test('keeps its own change while that waits to be sent', () async {
      await s.repos.patients.upsert(
        ctx,
        patient(firstName: 'Mine').copyWith(updatedAt: ahead),
      );
      changedElsewhere();
      await engine.pullSince(null);
      final p = (await s.repos.patients.getById(patientId))!;
      expect(p.firstName, 'Mine');
    });
  });
}
