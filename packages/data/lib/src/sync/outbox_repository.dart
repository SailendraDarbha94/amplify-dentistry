import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../db/converters.dart';
import '../db/tables_clinic.dart';
import 'outbox_role_holds.dart';

export 'outbox_role_holds.dart' show RoleHold;

/// Reads, holds and acknowledges `sync_outbox` rows. `ack` stamps `ackedAt`
/// and pending queries exclude acknowledged rows; only [clearSent] deletes,
/// and only rows the server confirmed some time ago. Besides `pending`, an unacknowledged row can be `quarantined`
/// (rejected by the server for good), `blockedBy` (waiting on a quarantined
/// parent), `awaitingRole` (refused for the signed-in account's role,
/// waiting for an account whose role may write it) or `discarded` (dropped
/// by the repair service); only `pending` rows are pushed.
abstract class OutboxRepository {
  /// Pending (unacknowledged, status `pending`) rows, oldest first.
  Future<List<OutboxEntry>> pending(String clinicId, {int limit = 200});

  /// Number of pending rows.
  Future<int> pendingCount(String clinicId);

  /// Stream of the number of pending rows.
  Stream<int> watchPendingCount(String clinicId);

  /// Unacknowledged rows held back (`quarantined` or `blockedBy`), oldest
  /// first.
  Future<List<OutboxEntry>> held(String clinicId);

  /// Number of held rows.
  Future<int> heldCount(String clinicId);

  /// Stream of the number of held rows.
  Stream<int> watchHeldCount(String clinicId);

  /// One entry by id, or null.
  Future<OutboxEntry?> byId(String id);

  /// Every unacknowledged entry (any status) of one row.
  Future<List<OutboxEntry>> unackedForRow(String targetTable, String rowId);

  /// Unacknowledged `pending` entries of [targetTable] for the clinic.
  Future<List<OutboxEntry>> pendingForTable(
    String clinicId,
    String targetTable,
  );

  /// Unacknowledged entries whose `blockedBy` is one of [parentIds].
  Future<List<OutboxEntry>> blockedBy(Iterable<String> parentIds);

  /// Marks rows as acknowledged by the server.
  Future<void> ack(Iterable<String> ids, {DateTime? at});

  /// Acknowledges the held (`quarantined` / `blockedBy` / `awaitingRole`)
  /// entries of the given rows of [targetTable]: a later write of the same
  /// row reached the server, so the older held state is obsolete.
  Future<int> ackHeldRows(
    String targetTable,
    Iterable<String> rowIds, {
    DateTime? at,
  });

  /// Records a failed upload attempt (increments `attempts`, stores the
  /// error).
  Future<void> recordFailure(String id, String error);

  /// Records one failed attempt on every row in [ids] (same bookkeeping as
  /// [recordFailure], one statement). [error] is an error class, never a
  /// payload.
  Future<void> recordFailures(Iterable<String> ids, String error);

  /// Holds [ids] as `quarantined` with the error class and the server's
  /// status code; also counts one attempt.
  Future<void> quarantine(
    Iterable<String> ids, {
    required String error,
    int? statusCode,
  });

  /// Holds [ids] as `blockedBy` the quarantined entry [parentId].
  Future<void> block(Iterable<String> ids, {required String parentId});

  /// Holds every `pending` entry of [targetTable] for the clinic as
  /// `awaitingRole` (the signed-in account's role may not write the table),
  /// with the error class and the server's status code, and counts one
  /// attempt. Returns how many entries were held.
  Future<int> holdForRole(
    String clinicId,
    String targetTable, {
    required String error,
    int? statusCode,
  });

  /// Returns the `awaitingRole` entries of [targetTables] to `pending`
  /// (an account whose role may write them is linked); returns how many.
  Future<int> releaseRoleHolds(String clinicId, Iterable<String> targetTables);

  /// Entries held for a role, per group of tables (`SyncWriters` order);
  /// empty when none are held.
  Future<List<RoleHold>> roleHolds(String clinicId);

  /// Stream of [roleHolds].
  Stream<List<RoleHold>> watchRoleHolds(String clinicId);

  /// Returns [ids] to `pending` (clears `blockedBy`).
  Future<void> requeue(Iterable<String> ids);

  /// Marks [ids] `discarded` and acknowledged: they will never be sent.
  Future<void> discard(Iterable<String> ids, {DateTime? at});

  /// Releases `blockedBy` entries whose parent entry has since been
  /// acknowledged (a later write of the parent row was accepted); returns
  /// how many went back to `pending`.
  Future<int> releaseBlocked(String clinicId);

  /// Whether [rowId] of [targetTable] still has an unacknowledged entry (of
  /// any status: a held local change still protects the local row).
  Future<bool> hasPending(String targetTable, String rowId);

  /// Those of [rowIds] for which [hasPending] holds.
  Future<Set<String>> pendingAmong(String targetTable, Iterable<String> rowIds);

  /// Sets `ackedAt` to [at] on the sent rows acknowledged at or after [from]
  /// and, when given, before [to]; returns how many (`SentCopies`).
  Future<int> restampSent(
    String clinicId, {
    required DateTime from,
    required DateTime at,
    DateTime? to,
  });

  /// Deletes up to [limit] rows of [tables] that were sent and acknowledged
  /// before [confirmedBefore]; returns how many.
  ///
  /// Left alone, whatever their age: rows that are not acknowledged, rows
  /// that ever ended `quarantined`, `blockedBy`, `awaitingRole` or
  /// `discarded`, and a row another one still names as the parent it waits
  /// for ([releaseBlocked] has to find it).
  Future<int> clearSent(
    String clinicId, {
    required DateTime confirmedBefore,
    required Set<String> tables,
    required int limit,
  });
}

/// Drift implementation of [OutboxRepository].
class DriftOutboxRepository extends DatabaseAccessor<AppDatabase>
    with OutboxRoleHoldQueries
    implements OutboxRepository {
  /// Creates the repository over [db].
  DriftOutboxRepository(super.db);

  $SyncOutboxTable get _t => attachedDatabase.syncOutbox;

  static const List<OutboxStatus> _heldStatuses = [
    OutboxStatus.quarantined,
    OutboxStatus.blockedBy,
  ];

  /// Every hold a later accepted write of the same row makes obsolete.
  static const List<OutboxStatus> _supersededStatuses = [
    ..._heldStatuses,
    OutboxStatus.awaitingRole,
  ];

  Expression<bool> _unacked($SyncOutboxTable t, String clinicId) =>
      t.clinicId.equals(clinicId) & t.ackedAt.isNull();

  Expression<bool> _isPending($SyncOutboxTable t, String clinicId) =>
      _unacked(t, clinicId) & t.status.equalsValue(OutboxStatus.pending);

  Expression<bool> _isHeld($SyncOutboxTable t, String clinicId) =>
      _unacked(t, clinicId) & t.status.isInValues(_heldStatuses);

  List<OrderingTerm Function($SyncOutboxTable)> get _oldestFirst => [
    (t) => OrderingTerm.asc(t.createdAt),
    (t) => OrderingTerm.asc(t.rowId),
  ];

  @override
  Future<List<OutboxEntry>> pending(String clinicId, {int limit = 200}) =>
      (select(_t)
            ..where((t) => _isPending(t, clinicId))
            ..orderBy(_oldestFirst)
            ..limit(limit))
          .get();

  Selectable<int> _count(Expression<bool> where) {
    final c = countAll();
    return (selectOnly(_t)
          ..addColumns([c])
          ..where(where))
        .map((row) => row.read(c) ?? 0);
  }

  @override
  Future<int> pendingCount(String clinicId) =>
      _count(_isPending(_t, clinicId)).getSingle();

  @override
  Stream<int> watchPendingCount(String clinicId) =>
      _count(_isPending(_t, clinicId)).watchSingle();

  @override
  Future<List<OutboxEntry>> held(String clinicId) =>
      (select(_t)
            ..where((t) => _isHeld(t, clinicId))
            ..orderBy(_oldestFirst))
          .get();

  @override
  Future<int> heldCount(String clinicId) =>
      _count(_isHeld(_t, clinicId)).getSingle();

  @override
  Stream<int> watchHeldCount(String clinicId) =>
      _count(_isHeld(_t, clinicId)).watchSingle();

  @override
  Future<OutboxEntry?> byId(String id) =>
      (select(_t)..where((t) => t.id.equals(id))).getSingleOrNull();

  @override
  Future<List<OutboxEntry>> unackedForRow(String targetTable, String rowId) =>
      (select(_t)
            ..where(
              (t) =>
                  t.targetTable.equals(targetTable) &
                  t.rowId.equals(rowId) &
                  t.ackedAt.isNull(),
            )
            ..orderBy(_oldestFirst))
          .get();

  @override
  Future<List<OutboxEntry>> pendingForTable(
    String clinicId,
    String targetTable,
  ) =>
      (select(_t)
            ..where(
              (t) =>
                  _isPending(t, clinicId) & t.targetTable.equals(targetTable),
            )
            ..orderBy(_oldestFirst))
          .get();

  @override
  Future<List<OutboxEntry>> blockedBy(Iterable<String> parentIds) {
    final list = parentIds.toList();
    if (list.isEmpty) return Future.value(const []);
    return (select(_t)
          ..where((t) => t.ackedAt.isNull() & t.blockedBy.isIn(list))
          ..orderBy(_oldestFirst))
        .get();
  }

  @override
  Future<void> ack(Iterable<String> ids, {DateTime? at}) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await (update(_t)..where((t) => t.id.isIn(list))).write(
      SyncOutboxCompanion(ackedAt: Value((at ?? DateTime.now()).toUtc())),
    );
  }

  @override
  Future<int> ackHeldRows(
    String targetTable,
    Iterable<String> rowIds, {
    DateTime? at,
  }) async {
    final list = rowIds.toList();
    if (list.isEmpty) return 0;
    return (update(_t)..where(
          (t) =>
              t.targetTable.equals(targetTable) &
              t.rowId.isIn(list) &
              t.ackedAt.isNull() &
              t.status.isInValues(_supersededStatuses),
        ))
        .write(
          SyncOutboxCompanion(ackedAt: Value((at ?? DateTime.now()).toUtc())),
        );
  }

  @override
  Future<void> recordFailure(String id, String error) =>
      recordFailures([id], error);

  @override
  Future<void> recordFailures(Iterable<String> ids, String error) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    final marks = List.filled(list.length, '?').join(', ');
    await customUpdate(
      'UPDATE sync_outbox SET attempts = attempts + 1, last_error = ? '
      'WHERE id IN ($marks)',
      variables: [
        Variable.withString(error),
        for (final id in list) Variable.withString(id),
      ],
      updates: {_t},
    );
  }

  @override
  Future<void> quarantine(
    Iterable<String> ids, {
    required String error,
    int? statusCode,
  }) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    final marks = List.filled(list.length, '?').join(', ');
    await customUpdate(
      'UPDATE sync_outbox SET attempts = attempts + 1, last_error = ?, '
      "status = 'quarantined', server_status_code = ?, blocked_by = NULL "
      'WHERE id IN ($marks)',
      variables: [
        Variable.withString(error),
        Variable<int>(statusCode),
        for (final id in list) Variable.withString(id),
      ],
      updates: {_t},
    );
  }

  @override
  Future<void> block(Iterable<String> ids, {required String parentId}) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await (update(_t)..where((t) => t.id.isIn(list))).write(
      SyncOutboxCompanion(
        status: const Value(OutboxStatus.blockedBy),
        blockedBy: Value(parentId),
      ),
    );
  }

  @override
  Future<void> requeue(Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await (update(_t)..where((t) => t.id.isIn(list))).write(
      const SyncOutboxCompanion(
        status: Value(OutboxStatus.pending),
        blockedBy: Value(null),
      ),
    );
  }

  @override
  Future<void> discard(Iterable<String> ids, {DateTime? at}) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await (update(_t)..where((t) => t.id.isIn(list))).write(
      SyncOutboxCompanion(
        status: const Value(OutboxStatus.discarded),
        ackedAt: Value((at ?? DateTime.now()).toUtc()),
      ),
    );
  }

  @override
  Future<int> releaseBlocked(String clinicId) => customUpdate(
    "UPDATE sync_outbox SET status = 'pending', blocked_by = NULL "
    "WHERE clinic_id = ? AND acked_at IS NULL AND status = 'blockedBy' "
    'AND blocked_by IN (SELECT id FROM sync_outbox '
    "WHERE acked_at IS NOT NULL AND status <> 'discarded')",
    variables: [Variable.withString(clinicId)],
    updates: {_t},
  );

  @override
  Future<bool> hasPending(String targetTable, String rowId) async {
    final rows = await customSelect(
      'SELECT 1 FROM sync_outbox WHERE target_table = ? AND row_id = ? '
      'AND acked_at IS NULL LIMIT 1',
      variables: [Variable.withString(targetTable), Variable.withString(rowId)],
      readsFrom: {_t},
    ).get();
    return rows.isNotEmpty;
  }

  @override
  Future<Set<String>> pendingAmong(
    String targetTable,
    Iterable<String> rowIds,
  ) async {
    final wanted = rowIds.toSet();
    if (wanted.isEmpty) return const {};
    final rows = await customSelect(
      'SELECT DISTINCT row_id FROM sync_outbox '
      'WHERE target_table = ? AND acked_at IS NULL',
      variables: [Variable.withString(targetTable)],
      readsFrom: {_t},
    ).get();
    return {for (final r in rows) r.read<String>('row_id')}..retainAll(wanted);
  }

  /// Sent and accepted: acknowledged, and not from one of the holds or from
  /// a discard, which keep their status when they are acknowledged.
  Expression<bool> _isSent($SyncOutboxTable t, String clinicId) =>
      t.clinicId.equals(clinicId) &
      t.ackedAt.isNotNull() &
      t.status.equalsValue(OutboxStatus.pending);

  static String _sql(DateTime at) => const IsoUtcDateTimeConverter().toSql(at);

  @override
  Future<int> restampSent(
    String clinicId, {
    required DateTime from,
    required DateTime at,
    DateTime? to,
  }) =>
      (update(_t)..where((t) {
            final since =
                _isSent(t, clinicId) &
                t.ackedAt.isBiggerOrEqualValue(_sql(from));
            return to == null
                ? since
                : since & t.ackedAt.isSmallerThanValue(_sql(to));
          }))
          .write(SyncOutboxCompanion(ackedAt: Value(at.toUtc())));

  @override
  Future<int> clearSent(
    String clinicId, {
    required DateTime confirmedBefore,
    required Set<String> tables,
    required int limit,
  }) {
    if (tables.isEmpty) return Future.value(0);
    final marks = List.filled(tables.length, '?').join(', ');
    return customUpdate(
      'DELETE FROM sync_outbox WHERE id IN (SELECT o.id FROM sync_outbox o '
      "WHERE o.clinic_id = ? AND o.status = 'pending' "
      'AND o.acked_at IS NOT NULL AND o.acked_at < ? '
      'AND o.target_table IN ($marks) '
      'AND NOT EXISTS (SELECT 1 FROM sync_outbox w '
      'WHERE w.clinic_id = o.clinic_id AND w.acked_at IS NULL '
      "AND w.status = 'blockedBy' AND w.blocked_by = o.id) LIMIT ?)",
      variables: [
        Variable.withString(clinicId),
        Variable.withString(_sql(confirmedBefore)),
        for (final t in tables) Variable.withString(t),
        Variable.withInt(limit),
      ],
      updates: {_t},
      updateKind: UpdateKind.delete,
    );
  }
}
