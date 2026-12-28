import 'dart:convert';
import 'dart:math';

import 'package:ampdent_data/ampdent_data.dart';
// ignore: implementation_imports
import 'package:ampdent_data/src/db/app_database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'sync_helpers.dart';

/// Copies of sent changes go 30 days after the server confirmed them, and
/// nothing else ever does, whatever the phone's clock says.
void main() {
  late SyncTestEnv s;

  /// How far the phone's clock is off the server's.
  late Duration off;

  setUp(() async {
    s = await SyncTestEnv.open(withPatient: false);
    off = Duration.zero;
    s.clock = () => s.fake.now.add(off);
  });
  tearDown(() => s.close());

  Future<void> write(String id, {String name = 'Asha'}) => s.repos.patients
      .upsert(ctx, patient(id: id, number: 'P-$id', firstName: name));

  Future<List<OutboxEntry>> copies([String? id]) async => [
    for (final e in await s.db.select(s.db.syncOutbox).get())
      if (id == null || e.rowId == id) e,
  ];

  /// Another phone changes something, so the next pull shows the server time.
  var others = 0;
  void elsewhere() => s.fake.seed(
    'patients',
    s.serverRow(
      'patients',
      patient(id: 'o${others++}', number: 'P-O$others').toInsertable(),
    ),
  );

  Future<void> later(SupabaseSyncEngine engine, int days) async {
    s.fake.passTime(Duration(days: days));
    elsewhere();
    await engine.syncNow();
  }

  test(
    'a sent copy goes after 30 days, the record and its history stay',
    () async {
      final engine = s.engine();
      await write('a');
      await engine.syncNow();
      expect(await copies('a'), hasLength(1));

      await later(engine, 29);
      expect(await copies('a'), hasLength(1));

      await later(engine, 2);
      expect(await copies('a'), isEmpty);
      expect((await s.repos.patients.getById('a'))!.firstName, 'Asha');
      expect(
        await s.repos.audit.forEntity(clinicId, 'Patient', 'a'),
        isNotEmpty,
      );
      expect(s.fake.row('patients', 'a'), isNotNull);

      // And the row syncs on as before.
      await write('a', name: 'Usha');
      await engine.syncNow();
      expect(s.fake.row('patients', 'a')!['first_name'], 'Usha');
    },
  );

  group('never cleared, however old:', () {
    Future<void> years(SupabaseSyncEngine engine) async {
      for (var i = 0; i < 4; i++) {
        await later(engine, 400);
      }
    }

    test('a change that has not been sent', () async {
      final engine = s.engine();
      await engine.syncNow();
      await write('a');
      for (var i = 0; i < 3; i++) {
        s.fake.passTime(const Duration(days: 400));
        elsewhere();
        // It pulls, but nothing it sends gets through.
        s.fake.rejectTables['patients'] = 503;
        await engine.pushPending();
        await engine.pullSince(null);
      }
      expect((await copies('a')).single.ackedAt, isNull);
      s.fake.rejectTables.clear();
      await engine.syncNow();
      expect(s.fake.row('patients', 'a'), isNotNull);
    });

    test('a change the server rejected, and those behind it', () async {
      final engine = s.engine();
      await write('a');
      await s.repos.appointments.upsert(
        ctx,
        appointment(id: 'a-1').copyWith(patientId: 'a'),
      );
      s.fake.rejectRows['a'] = 409;
      await years(engine);
      expect((await copies('a')).single.status, OutboxStatus.quarantined);
      expect((await copies('a-1')).single.status, OutboxStatus.blockedBy);

      // Both can still be sent.
      s.fake.rejectRows.clear();
      await engine.repair.retry((await copies('a')).single.id);
      await engine.syncNow();
      expect(s.fake.row('patients', 'a'), isNotNull);
      expect(s.fake.row('appointments', 'a-1'), isNotNull);
    });

    test('a rejected change that a later one replaced', () async {
      final engine = s.engine();
      await write('a');
      s.fake.rejectRows['a'] = 409;
      await engine.syncNow();
      s.fake.rejectRows.clear();
      await write('a', name: 'Usha');
      await years(engine);
      final left = await copies('a');
      expect(left.single.status, OutboxStatus.quarantined);
      expect(left.single.ackedAt, isNotNull);
    });

    test('a discarded change', () async {
      final engine = s.engine();
      await write('a');
      s.fake.rejectRows['a'] = 409;
      await engine.syncNow();
      await engine.repair.discardLocalChange(
        (await copies('a')).single.id,
        ctx,
      );
      await years(engine);
      expect((await copies('a')).single.status, OutboxStatus.discarded);
    });

    test('a change held for a role', () async {
      final engine = s.engine();
      await engine.syncNow();
      await write('a');
      await s.repos.outbox.holdForRole(clinicId, 'patients', error: 'role');
      for (var i = 0; i < 3; i++) {
        s.fake.passTime(const Duration(days: 400));
        elsewhere();
        await engine.pullSince(null);
      }
      expect((await copies('a')).single.status, OutboxStatus.awaitingRole);
    });

    test('a sent change that another one still waits behind', () async {
      final engine = s.engine();
      await write('a');
      await engine.syncNow();
      final parent = (await copies('a')).single.id;
      await write('b');
      final child = (await copies('b')).single.id;
      await s.repos.outbox.block([child], parentId: parent);
      s.fake.passTime(const Duration(days: 90));
      elsewhere();
      await engine.pullSince(null);
      expect(await copies('a'), hasLength(1));

      // The next push finds the parent, releases the change and sends it.
      await write('c');
      await engine.syncNow();
      expect(s.fake.row('patients', 'b'), isNotNull);
      await later(engine, 31);
      expect(await copies('a'), isEmpty);
    });

    test('a copy of another clinic, or of a table that is not sent', () async {
      final engine = s.engine();
      await write('a');
      await engine.syncNow();
      Future<void> put(String id, String clinic, String table) => s.db
          .into(s.db.syncOutbox)
          .insert(
            SyncOutboxCompanion.insert(
              id: id,
              clinicId: clinic,
              targetTable: table,
              rowId: id,
              operation: OutboxOperation.insert,
              payload: const {},
              createdAt: DateTime.utc(2020),
              ackedAt: Value(DateTime.utc(2020)),
            ),
          );
      await put('x', 'other-clinic', 'patients');
      await put('y', clinicId, 'drugs');
      await put('z', clinicId, 'perio_site_readings');
      await later(engine, 60);
      expect(await copies('a'), isEmpty);
      expect(
        {for (final e in await copies()) e.id}.containsAll('xyz'.split('')),
        isTrue,
      );
    });
  });

  group('the phone clock', () {
    test('set far ahead does not make a copy old', () async {
      final engine = s.engine();
      await write('a');
      await engine.syncNow();
      off = const Duration(days: 3650);
      await later(engine, 1);
      await later(engine, 27);
      expect(await copies('a'), hasLength(1));
      await later(engine, 3);
      expect(await copies('a'), isEmpty);
    });

    test('set far ahead while sending keeps the copy, and once it is right '
        'again the copy goes 30 days later', () async {
      final engine = s.engine();
      off = const Duration(days: 3650);
      await write('a');
      await engine.syncNow();
      await later(engine, 40);
      expect(await copies('a'), hasLength(1));
      off = Duration.zero;
      await later(engine, 2);
      await later(engine, 29);
      expect(await copies('a'), hasLength(1));
      await later(engine, 2);
      expect(await copies('a'), isEmpty);
    });

    test('far behind, after weeks offline, does not make a copy old', () async {
      final engine = s.engine();
      await engine.syncNow();
      elsewhere();
      await engine.syncNow();
      s.fake.passTime(const Duration(days: 29));
      off = const Duration(days: -3000);
      await write('a');
      await engine.syncNow();
      off = Duration.zero;
      await later(engine, 2);
      await later(engine, 27);
      expect(await copies('a'), hasLength(1));
      await later(engine, 2);
      expect(await copies('a'), isEmpty);
    });

    test('years behind for a while does not restart the wait of older '
        'copies', () async {
      final engine = s.engine();
      await write('a');
      await engine.syncNow();
      await later(engine, 20);
      off = const Duration(days: -3000);
      await write('b');
      await engine.syncNow();
      off = Duration.zero;
      await later(engine, 11);
      expect(await copies('a'), isEmpty);
      expect(await copies('b'), hasLength(1));
    });
  });

  test('a phone that never pulled clears nothing', () async {
    await write('a');
    await s.repos.outbox.ack([
      (await copies('a')).single.id,
    ], at: DateTime.utc(2020));
    await s.state.resetWatermarks();
    final cleaner = SentCopies(
      outbox: s.repos.outbox,
      syncState: s.state,
      clinicId: clinicId,
      clock: s.clock!,
    );
    expect(await cleaner.clear(), 0);
    expect(await copies('a'), hasLength(1));
  });

  test(
    'years of copies go over several syncs, and it then rests a day',
    () async {
      final engine = s.engine();
      await engine.syncNow();
      const total = SentCopies.perStep * SentCopies.stepsPerRun + 700;
      await s.db.batch((b) {
        b.insertAll(s.db.syncOutbox, [
          for (var i = 0; i < total; i++)
            SyncOutboxCompanion.insert(
              id: 'old-$i',
              clinicId: clinicId,
              targetTable: 'patients',
              rowId: 'old-$i',
              operation: OutboxOperation.insert,
              payload: const {},
              createdAt: DateTime.utc(2020),
              ackedAt: Value(DateTime.utc(2020)),
            ),
        ]);
      });
      Future<int> old() async =>
          (await copies()).where((e) => e.id.startsWith('old-')).length;
      await later(engine, 2);
      expect(await old(), 700);
      elsewhere();
      await engine.syncNow();
      expect(await old(), 0);
    },
  );

  test('a failure while clearing does not fail the sync', () async {
    final engine = s.engine();
    await write('a');
    await engine.syncNow();
    await s.state.write(SyncStateKeys.sentClearedAt, 'not a time');
    await later(engine, 40);
    expect(engine.current.status, SyncStatus.idle);
    expect(await copies('a'), hasLength(1));
  });

  // Hundreds of random days: writes, failing and rejecting servers, retries,
  // discards, weeks offline, a clock that jumps years either way. After each
  // sync every copy that is gone must be one the server confirmed, at least
  // 30 days ago by the server's clock, with its content still in the history.
  for (var seed = 1; seed <= 4; seed++) {
    test('nothing unsent is ever cleared, run $seed', () async {
      final random = Random(seed);
      final engine = s.engine();
      final known = <String, OutboxEntry>{};
      final queuedAt = <String, DateTime>{};
      final confirmedAt = <String, DateTime>{};
      final gone = <String>{};
      const jumps = [0, 0, 0, 1, -1, 40, -40, 3650, -3650];

      Future<void> check() async {
        final now = s.fake.now;
        final present = {for (final e in await copies()) e.id: e};
        for (final e in present.values) {
          known[e.id] = e;
          queuedAt.putIfAbsent(e.id, () => now);
          if (e.ackedAt != null) confirmedAt.putIfAbsent(e.id, () => now);
        }
        for (final id in known.keys) {
          if (present.containsKey(id) || !gone.add(id)) continue;
          final e = known[id]!;
          expect(e.status, OutboxStatus.pending, reason: e.rowId);
          expect(e.ackedAt, isNotNull, reason: '${e.rowId} was never sent');
          expect(
            now.difference(confirmedAt[id]!),
            greaterThanOrEqualTo(SentCopies.keep),
            reason: '${e.rowId} went too early',
          );
          // The server, asked itself, took the row after this change.
          final keys = syncTablesByName[e.targetTable]!.keyColumns;
          final onServer = s.fake
              .rows(e.targetTable)
              .singleWhere((r) => keys.map((k) => r[k]).join(':') == e.rowId);
          expect(
            DateTime.parse('${onServer['updated_at']}').isAfter(queuedAt[id]!),
            isTrue,
            reason: '${e.rowId} never reached the server',
          );
          final history = await (s.db.select(
            s.db.auditEvents,
          )..where((t) => t.entityId.equals(e.rowId))).get();
          expect([
            for (final h in history) jsonEncode(h.after),
          ], contains(jsonEncode(e.payload)));
        }
      }

      await check();
      for (var day = 0; day < 150; day++) {
        s.fake.passTime(Duration(hours: random.nextInt(60)));
        if (random.nextInt(12) == 0) {
          off = Duration(days: jumps[random.nextInt(jumps.length)]);
        }
        final id = 'p${random.nextInt(25)}';
        if (random.nextInt(3) > 0) await write(id, name: 'N$day');
        if (random.nextInt(4) == 0) elsewhere();
        // Writes, reads or single rows refused. (Not a 503 on a read: the
        // client itself retries that, in real seconds.)
        s.fake.rejectTables.clear();
        s.fake.refuseReads.clear();
        s.fake.rejectRows.clear();
        if (random.nextInt(6) == 0) s.fake.rejectTables['patients'] = 503;
        if (random.nextInt(8) == 0) s.fake.refuseReads.add('appointments');
        if (random.nextInt(5) == 0) {
          s.fake.rejectRows['p${random.nextInt(25)}'] = 409;
        }
        await check();
        switch (random.nextInt(6)) {
          case 0:
            await engine.pushPending();
          case 1:
            await engine.pullSince(null);
          case 2:
            break; // offline
          default:
            await engine.syncNow();
        }
        await check();
        final held = await s.repos.outbox.held(clinicId);
        if (held.isNotEmpty && random.nextInt(4) == 0) {
          final one = held[random.nextInt(held.length)].id;
          if (random.nextBool()) {
            await engine.repair.retry(one);
          } else {
            await engine.repair.discardLocalChange(one, ctx);
          }
          await check();
        }
      }
      expect(gone, isNotEmpty);
    });
  }
}
