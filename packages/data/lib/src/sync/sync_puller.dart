/// Pulls server changes table by table with keyset paging and applies them
/// under the per-table conflict policy.
library;

import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:drift/drift.dart';
import 'package:supabase/supabase.dart' hide TableUpdate;

import '../db/app_database.dart';
import '../db/converters.dart';
import '../repositories/drift/drift_perio_repository.dart';
import 'outbox_repository.dart';
import 'patient_number_repair.dart';
import 'row_codec.dart';
import 'sync_errors.dart';
import 'sync_state_repository.dart';
import 'sync_tables.dart';

/// Per-table outcome of a pull.
class TablePullReport {
  /// Creates a report.
  TablePullReport(this.table);

  /// Table name.
  final String table;

  /// Rows inserted locally.
  int inserted = 0;

  /// Rows overwritten locally (last-writer-wins).
  int updated = 0;

  /// Rows kept because a local write is still pending.
  int keptPending = 0;

  /// Rows kept because the local copy is the same or at least as new.
  int keptNewer = 0;

  /// Rows kept because the table is append-only.
  int keptAppendOnly = 0;

  /// Rows fetched from the server.
  int fetched = 0;

  @override
  String toString() =>
      '$table: fetched $fetched, inserted $inserted, updated $updated, '
      'kept pending $keptPending, newer $keptNewer, append-only '
      '$keptAppendOnly';
}

/// Outcome of a pull across all tables.
class PullReport {
  /// Creates a report.
  const PullReport(this.tables, {required this.wasFull});

  /// Per-table reports in sync order.
  final List<TablePullReport> tables;

  /// Whether the pull started with no watermarks (first full pull).
  final bool wasFull;

  /// Rows fetched across tables.
  int get fetched => tables.fold(0, (n, t) => n + t.fetched);

  /// Rows written locally across tables.
  int get applied => tables.fold(0, (n, t) => n + t.inserted + t.updated);
}

/// A table's first page, the stored mark it was asked with ([mark] null: a
/// pull from the start, or from the caller's `since`) and when it was asked.
typedef _FirstPage = ({
  List<Map<String, dynamic>> rows,
  SyncWatermark? mark,
  DateTime askedAt,
});

/// Pulls one clinic's rows for every synced table.
class TablePuller {
  /// Creates the puller.
  TablePuller({
    required this.db,
    required this.client,
    required this.syncState,
    required this.outbox,
    required this.clinicId,
    this.pageSize = 1000,
    this.parallelRequests = 6,
    this.includeServerAuthored = false,
    this.numberRepair,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// How far below a table's mark a pull looks again until the mark is
  /// settled. The server stamps a row when its request starts and shows it
  /// when the request ends, so of two phones sending at once the earlier
  /// stamp can appear after the later one was already pulled: below the mark,
  /// where no pull would ever look again. Supabase stops a phone's request
  /// after 8 seconds; the rest is margin.
  static const Duration lateWindow = Duration(seconds: 60);

  final DateTime Function() _clock;

  static const Logger _log = Logger('TablePuller');

  /// Local database.
  final AppDatabase db;

  /// Supabase client (REST only).
  final SupabaseClient client;

  /// Watermark store.
  final SyncStateRepository syncState;

  /// Outbox, consulted so pending local rows are not overwritten.
  final OutboxRepository outbox;

  /// Clinic to pull.
  final String clinicId;

  /// Rows per page.
  final int pageSize;

  /// How many tables are asked for their first page at the same time.
  final int parallelRequests;

  /// Frees a pulled patient's number when another local patient holds it,
  /// so the pull never trips the local unique index (null: no repair).
  final PatientNumberRepair? numberRepair;

  /// Whether tables flagged `SyncTable.skipServerAuthored` (`audit_events`)
  /// also pull the rows the server wrote itself (`device_id = 'server'` or
  /// no actor). Off by default: the server audits every phone's upsert, so
  /// those rows would duplicate the local event of the same write.
  final bool includeServerAuthored;

  /// Pulls every table. With [since] non-null every watermark is lowered to
  /// that instant first.
  ///
  /// Most tables have nothing new on most pulls, so the time goes into
  /// waiting for one answer after another: the first pages are requested
  /// [parallelRequests] at a time. They are applied one table at a time in
  /// [syncTables] order, parents before the rows that reference them.
  Future<PullReport> pullAll({DateTime? since}) async {
    final wasFull = await syncState.hasNoWatermarks;
    final reports = <TablePullReport>[];
    final firstPages = [
      for (final _ in syncTables) Completer<_FirstPage>()..future.ignore(),
    ];
    var next = 0;
    var stopped = false;
    Future<void> request() async {
      while (!stopped && next < syncTables.length) {
        final i = next++;
        try {
          firstPages[i].complete(await _firstPage(syncTables[i], since));
        } catch (e, st) {
          // Reported when its turn comes; the tables before it still apply.
          firstPages[i].completeError(e, st);
        }
      }
    }

    final requests = [for (var i = 0; i < parallelRequests; i++) request()];
    try {
      for (final (i, table) in syncTables.indexed) {
        reports.add(await _pullTable(table, await firstPages[i].future));
      }
    } finally {
      // A pull that failed must not leave requests behind that overlap the
      // next push.
      stopped = true;
      await Future.wait(requests);
    }
    if (wasFull) {
      await syncState.writeInstant(
        SyncStateKeys.lastFullSyncAt,
        DateTime.now().toUtc(),
      );
    }
    return PullReport(reports, wasFull: wasFull);
  }

  /// Pulls one table page by page, advancing its watermark after each page.
  Future<TablePullReport> pullTable(SyncTable table, {DateTime? since}) async =>
      _pullTable(table, await _firstPage(table, since));

  Future<_FirstPage> _firstPage(SyncTable table, DateTime? since) async {
    final mark = await syncState.watermark(table.name);
    final askedAt = _clock();
    if (since != null) {
      final from = mark == null || parseInstant(mark.updatedAt).isAfter(since)
          ? SyncWatermark(encodeIsoUtc(since))
          : mark;
      return (rows: await _page(table, from), mark: null, askedAt: askedAt);
    }
    final from = mark == null || mark.settled
        ? mark
        : SyncWatermark(
            encodeIsoUtc(parseInstant(mark.updatedAt).subtract(lateWindow)),
          );
    return (rows: await _page(table, from), mark: mark, askedAt: askedAt);
  }

  /// Whether a row stamped [updatedAt] with [key] lies above [mark].
  static bool _isAbove(SyncWatermark mark, String updatedAt, String key) {
    final order = parseInstant(updatedAt)
        .compareTo(parseInstant(mark.updatedAt));
    if (order != 0) return order > 0;
    final last = mark.lastKey;
    return last == null || key.compareTo(last) > 0;
  }

  Future<TablePullReport> _pullTable(SyncTable table, _FirstPage first) async {
    final report = TablePullReport(table.name);
    final codec = SyncRowCodec(
      _tableInfo(table.name),
      jsonTextColumns: table.jsonTextColumns,
    );
    var rows = first.rows;
    final mark = first.mark;
    var moved = false;
    while (rows.isNotEmpty) {
      report.fetched += rows.length;
      final page = [for (final r in rows) r.cast<String, Object?>()];
      await db.transaction(() => _applyPage(table, codec, page, report, mark));
      final last = rows.last;
      final wm = SyncWatermark(
        '${last['updated_at']}',
        lastKey: '${last[table.orderKey]}',
        reachedAt: _clock(),
      );
      // Rows looked at again below the mark never move it back.
      if (mark == null || _isAbove(mark, wm.updatedAt, wm.lastKey!)) {
        await syncState.setWatermark(table.name, wm);
        moved = true;
      }
      if (rows.length < pageSize) break;
      rows = await _page(table, wm);
    }
    if (mark != null && !moved && !mark.settled) {
      await _settle(table, mark, first.askedAt);
    }
    if (report.fetched > 0) _log.info('$report');
    return report;
  }

  /// Nothing came in above [mark], and the rows just below it were looked at
  /// again at [now]: once that is [lateWindow] after the mark was reached, the next
  /// pulls ask only for what is above it.
  Future<void> _settle(
    SyncTable table,
    SyncWatermark mark,
    DateTime now,
  ) async {
    final reached = mark.reachedAt;
    final waited = reached == null ? null : now.difference(reached);
    // A mark of an older build has no time, and a clock set back tells none:
    // the wait starts here.
    final unknown = waited == null || waited.isNegative;
    if (!unknown && waited < lateWindow) return;
    await syncState.setWatermark(
      table.name,
      SyncWatermark(
        mark.updatedAt,
        lastKey: mark.lastKey,
        reachedAt: unknown ? now : reached,
        settled: !unknown,
      ),
    );
  }

  Future<List<Map<String, dynamic>>> _page(
    SyncTable table,
    SyncWatermark? wm,
  ) async {
    var q = client.from(table.name).select().eq(table.scopeColumn, clinicId);
    if (table.skipServerAuthored && !includeServerAuthored) {
      q = q.neq('device_id', 'server').not('actor_id', 'is', null);
    }
    if (wm != null) {
      q = wm.lastKey == null
          ? q.gt('updated_at', wm.updatedAt)
          : q.or(
              'updated_at.gt."${wm.updatedAt}",'
              'and(updated_at.eq."${wm.updatedAt}",'
              '${table.orderKey}.gt."${wm.lastKey}")',
            );
    }
    try {
      return await q
          .order('updated_at', ascending: true)
          .order(table.orderKey, ascending: true)
          .limit(pageSize);
    } catch (e) {
      throw classifySyncError(e, table: table.name);
    }
  }

  /// Writes one page under the conflict policy. What the policy needs to
  /// know about the page's rows is read once for all of them and new rows
  /// go in as one batch: a query per row made the first pull of a clinic
  /// with years of records take minutes.
  Future<void> _applyPage(
    SyncTable table,
    SyncRowCodec codec,
    List<Map<String, Object?>> page,
    TablePullReport report,
    SyncWatermark? mark,
  ) async {
    if (!table.hasIdKey || await _numbersCollide(table, page)) {
      // `settings` (a two-part key, few rows), and a page of patients whose
      // numbers must be freed one after the other.
      final numbers = table.name == 'patients'
          ? [for (final r in page) '${r['patient_number']}']
          : const <String>[];
      for (final row in page) {
        await _apply(table, codec, row, report, numbers, mark);
      }
      return;
    }
    final info = codec.table;
    final ids = [for (final r in page) '${r['id']}'];
    final marks = List.filled(ids.length, '?').join(', ');
    final vars = [for (final id in ids) Variable.withString(id)];
    final at = codec.hasUpdatedAt ? '"updated_at"' : 'NULL';
    final local = {
      for (final r
          in await db
              .customSelect(
                'SELECT "id", $at AS at FROM "${table.name}" '
                'WHERE "id" IN ($marks)',
                variables: vars,
              )
              .get())
        r.read<String>('id'): r.read<String?>('at'),
    };
    final fresh = [
      for (final r in page)
        if (!local.containsKey('${r['id']}')) codec.fromServer(r),
    ];
    if (fresh.isNotEmpty) {
      await db.batch((b) {
        for (final values in fresh) {
          final (sql, args) = codec.insertSql(values);
          b.customStatement(
            sql,
            [for (final v in args) v.value],
            [TableUpdate.onTable(info, kind: UpdateKind.insert)],
          );
        }
      });
      for (final values in fresh) {
        await _afterInsert(table, ['${values['id']}']);
      }
      report.inserted += fresh.length;
    }
    if (local.isEmpty) return;
    if (table.policy == SyncConflictPolicy.appendOnly) {
      report.keptAppendOnly += local.length;
      return;
    }
    final pending = await outbox.pendingAmong(table.name, local.keys);
    for (final row in page) {
      final id = '${row['id']}';
      if (!local.containsKey(id)) continue;
      if (pending.contains(id)) {
        report.keptPending++;
        continue;
      }
      if (_localIsNewer(table, row, local[id], mark)) {
        report.keptNewer++;
        continue;
      }
      final (sql, args) = codec.updateSql(
        codec.fromServer(row),
        table.keyColumns,
      );
      await db.customUpdate(sql, variables: args, updates: {info});
      report.updated++;
    }
  }

  /// Whether the local row, written at [localAt], stays as it is although
  /// nothing of it waits to be sent.
  ///
  /// A row above [mark] is newer than everything this phone has had from the
  /// server, its own sent changes included, so it always goes in. [localAt]
  /// is the phone's clock until the row has come back once, and on a phone
  /// whose clock runs ahead it would hide the change of another phone for as
  /// long as the clock is ahead, and then overwrite it. The two times are
  /// compared only for rows that a pull looks at again: below the mark, from
  /// the start, or from the caller's `since`.
  bool _localIsNewer(
    SyncTable table,
    Map<String, Object?> server,
    String? localAt,
    SyncWatermark? mark,
  ) {
    if (localAt == null) return false;
    final serverAt = '${server['updated_at']}';
    if (mark != null && _isAbove(mark, serverAt, '${server[table.orderKey]}')) {
      return false;
    }
    // Looked at again: a phone keeps milliseconds of the server's time, so
    // the row it already has must not pass for a later one. In a pull from
    // the start the finer time does win, which is how an upgrade that adds a
    // column has the rows it already holds filled in.
    final at = parseInstant(
      mark == null ? serverAt : normaliseServerTimestamp(serverAt),
    );
    return !at.isAfter(parseInstant(localAt));
  }

  /// Whether a patient of [page] comes with a number another local patient
  /// holds.
  Future<bool> _numbersCollide(
    SyncTable table,
    List<Map<String, Object?>> page,
  ) async {
    if (table.name != 'patients') return false;
    final byNumber = {
      for (final r in page) '${r['patient_number']}': '${r['id']}',
    };
    final marks = List.filled(byNumber.length, '?').join(', ');
    final holders = await db
        .customSelect(
          'SELECT "id", "patient_number" FROM "patients" '
          'WHERE "clinic_id" = ? AND "patient_number" IN ($marks)',
          variables: [
            Variable.withString(clinicId),
            for (final n in byNumber.keys) Variable.withString(n),
          ],
        )
        .get();
    return holders.any(
      (h) => byNumber[h.read<String>('patient_number')] != h.read<String>('id'),
    );
  }

  Future<void> _apply(
    SyncTable table,
    SyncRowCodec codec,
    Map<String, Object?> server,
    TablePullReport report,
    List<String> pageNumbers,
    SyncWatermark? mark,
  ) async {
    final values = codec.fromServer(server);
    final keyValues = [for (final c in table.keyColumns) '${values[c]}'];
    final where = table.keyColumns.map((c) => '"$c" = ?').join(' AND ');
    final selectCols = codec.hasUpdatedAt ? '"updated_at"' : '1 AS one';
    final local = await db
        .customSelect(
          'SELECT $selectCols FROM "${table.name}" WHERE $where',
          variables: [for (final v in keyValues) Variable.withString(v)],
        )
        .getSingleOrNull();
    final info = codec.table;
    if (local == null) {
      await _freeNumber(table, values, pageNumbers);
      final (sql, vars) = codec.insertSql(values);
      await db.customInsert(sql, variables: vars, updates: {info});
      await _afterInsert(table, keyValues);
      report.inserted++;
      return;
    }
    if (table.policy == SyncConflictPolicy.appendOnly) {
      report.keptAppendOnly++;
      return;
    }
    if (await outbox.hasPending(table.name, keyValues.join(':'))) {
      report.keptPending++;
      return;
    }
    final localAt = codec.hasUpdatedAt
        ? local.read<String>('updated_at')
        : null;
    if (_localIsNewer(table, server, localAt, mark)) {
      report.keptNewer++;
      return;
    }
    await _freeNumber(table, values, pageNumbers);
    final (sql, vars) = codec.updateSql(values, table.keyColumns);
    await db.customUpdate(sql, variables: vars, updates: {info});
    report.updated++;
  }

  /// The server owns a pulled patient's number: a local patient that holds
  /// it is renumbered first ([PatientNumberRepair]).
  Future<void> _freeNumber(
    SyncTable table,
    Map<String, Object?> values,
    List<String> pageNumbers,
  ) async {
    if (table.name != 'patients') return;
    await numberRepair?.freeNumber(values, alsoTaken: pageNumbers);
  }

  /// Local-only derived data that a pulled row must bring with it. The
  /// repositories build these on local writes; pulled rows bypass them.
  Future<void> _afterInsert(SyncTable table, List<String> keyValues) async {
    if (table.name != 'perio_exams') return;
    final exam = await (db.select(
      db.perioExams,
    )..where((t) => t.id.equals(keyValues.single))).getSingleOrNull();
    if (exam != null) await DriftPerioRepository.indexPerioSites(db, exam);
  }

  TableInfo<Table, Object?> _tableInfo(String name) =>
      db.allTables.firstWhere((t) => t.actualTableName == name);
}
