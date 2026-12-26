import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Records how SQLite reads the tables behind every select that runs.
class _PlanRecorder extends QueryInterceptor {
  final List<String> plans = [];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(
      executor,
      'EXPLAIN QUERY PLAN $statement',
      args,
    );
    plans.addAll(rows.map((r) => '${r['detail']}'));
    return super.runSelect(executor, statement, args);
  }
}

void main() {
  late AppDatabase db;
  late DriftRepositories repos;
  final recorder = _PlanRecorder();

  setUp(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase.fromExecutor(
      NativeDatabase.memory().interceptWith(recorder),
    );
    repos = DriftRepositories(db);
    await repos.clinics.createClinic(ctx, clinic());
    await repos.patients.upsert(ctx, patient());
  });
  tearDown(() => db.close());

  Future<List<String>> plansOf(Future<Object?> Function() read) async {
    recorder.plans.clear();
    await read();
    return [...recorder.plans];
  }

  test('a file from a build without the new indexes gets them once', () async {
    await db.customStatement('DROP INDEX sync_outbox_unacked');
    await db.customStatement('DROP INDEX procedures_patient');
    expect(
      await db.ensureIndexes(),
      unorderedEquals(['sync_outbox_unacked', 'procedures_patient']),
    );
    expect(await db.ensureIndexes(), isEmpty);
    expect(await repos.outbox.pendingCount(clinicId), greaterThan(0));
  });

  test(
    'what waits to be sent is found without reading what was sent',
    () async {
      final reads = {
        'count': () => repos.outbox.pendingCount(clinicId),
        'held count': () => repos.outbox.heldCount(clinicId),
        'pending rows': () => repos.outbox.pending(clinicId),
        'one row': () => repos.outbox.hasPending('patients', patientId),
        'entries of one row': () =>
            repos.outbox.unackedForRow('patients', patientId),
      };
      for (final MapEntry(key: name, value: read) in reads.entries) {
        final plans = await plansOf(read);
        expect(plans.first, contains('sync_outbox_unacked'), reason: name);
      }
    },
  );

  test('one patient is read without scanning every patient\'s rows', () async {
    final reads = {
      'procedures': () => repos.chart.proceduresForPatient(patientId),
      'invoices': () => repos.billing.invoicesForPatient(patientId),
      'export': () => repos.export.exportPatient(ctx, patientId),
    };
    for (final MapEntry(key: name, value: read) in reads.entries) {
      final plans = await plansOf(read);
      expect(plans, isNotEmpty);
      expect(plans.where((p) => p.startsWith('SCAN')), isEmpty, reason: name);
    }
  });

  test('the log of one record is read by record, oldest first', () async {
    await repos.patients.upsert(ctx, patient(firstName: 'Second'));
    late List<AuditEvent> events;
    final plans = await plansOf(
      () async =>
          events = await repos.audit.forEntity(clinicId, 'Patient', patientId),
    );
    expect(plans.first, contains('audit_events_entity'));
    expect(events.map((e) => e.action), [
      AuditAction.create,
      AuditAction.update,
    ]);
  });
}
