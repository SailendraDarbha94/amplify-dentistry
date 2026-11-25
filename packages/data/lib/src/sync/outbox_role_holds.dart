/// The outbox side of rows held for a role (`OutboxStatus.awaitingRole`):
/// the server refused them for the signed-in account's role, and they wait
/// for an account whose role may write their table (`SyncAccess`).
library;

import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'sync_tables.dart';

/// Outbox rows of one group of tables held for a role: shown as, for
/// example, "3 billing changes are waiting for an owner or receptionist
/// account".
class RoleHold {
  /// Creates a summary.
  const RoleHold({
    required this.writers,
    required this.rows,
    required this.entries,
  });

  /// Who may write the tables; [SyncWriters.roles] names who must sign in.
  final SyncWriters writers;

  /// Distinct rows held: one per changed record.
  final int rows;

  /// Outbox entries held (repeated writes of one row count each).
  final int entries;

  @override
  bool operator ==(Object other) =>
      other is RoleHold &&
      other.writers == writers &&
      other.rows == rows &&
      other.entries == entries;

  @override
  int get hashCode => Object.hash(writers, rows, entries);

  @override
  String toString() => 'RoleHold(${writers.name}, rows: $rows)';
}

/// Drift queries behind the role-hold methods of `OutboxRepository`, mixed
/// into `DriftOutboxRepository`.
mixin OutboxRoleHoldQueries on DatabaseAccessor<AppDatabase> {
  /// Holds every `pending` entry of [targetTable] for the clinic as
  /// `awaitingRole`, with the error class and the server's status code, and
  /// counts one attempt. Returns how many entries were held.
  Future<int> holdForRole(
    String clinicId,
    String targetTable, {
    required String error,
    int? statusCode,
  }) => customUpdate(
    'UPDATE sync_outbox SET attempts = attempts + 1, last_error = ?, '
    "status = 'awaitingRole', server_status_code = ?, blocked_by = NULL "
    'WHERE clinic_id = ? AND target_table = ? AND acked_at IS NULL '
    "AND status = 'pending'",
    variables: [
      Variable.withString(error),
      Variable<int>(statusCode),
      Variable.withString(clinicId),
      Variable.withString(targetTable),
    ],
    updates: {attachedDatabase.syncOutbox},
  );

  /// Returns the `awaitingRole` entries of [targetTables] to `pending`;
  /// returns how many.
  Future<int> releaseRoleHolds(
    String clinicId,
    Iterable<String> targetTables,
  ) async {
    final tables = targetTables.toList();
    if (tables.isEmpty) return 0;
    final marks = List.filled(tables.length, '?').join(', ');
    return customUpdate(
      "UPDATE sync_outbox SET status = 'pending', blocked_by = NULL "
      "WHERE clinic_id = ? AND acked_at IS NULL AND status = 'awaitingRole' "
      'AND target_table IN ($marks)',
      variables: [
        Variable.withString(clinicId),
        for (final t in tables) Variable.withString(t),
      ],
      updates: {attachedDatabase.syncOutbox},
    );
  }

  /// Entries held for a role, per group of tables ([SyncWriters] order).
  Future<List<RoleHold>> roleHolds(String clinicId) async =>
      _summarise(await _roleHoldRows(clinicId).get());

  /// Stream of [roleHolds].
  Stream<List<RoleHold>> watchRoleHolds(String clinicId) =>
      _roleHoldRows(clinicId).watch().map(_summarise);

  Selectable<QueryRow> _roleHoldRows(String clinicId) => customSelect(
    'SELECT target_table, COUNT(DISTINCT row_id) AS row_count, '
    'COUNT(*) AS entry_count FROM sync_outbox '
    'WHERE clinic_id = ? AND acked_at IS NULL '
    "AND status = 'awaitingRole' GROUP BY target_table",
    variables: [Variable.withString(clinicId)],
    readsFrom: {attachedDatabase.syncOutbox},
  );

  /// Per-table counts folded into one [RoleHold] per [SyncWriters] group.
  static List<RoleHold> _summarise(List<QueryRow> rows) {
    final rowCounts = <SyncWriters, int>{};
    final entryCounts = <SyncWriters, int>{};
    for (final r in rows) {
      final table = syncTablesByName[r.read<String>('target_table')];
      final writers = table?.writers ?? SyncWriters.members;
      rowCounts[writers] = (rowCounts[writers] ?? 0) + r.read<int>('row_count');
      entryCounts[writers] =
          (entryCounts[writers] ?? 0) + r.read<int>('entry_count');
    }
    return [
      for (final w in SyncWriters.values)
        if (rowCounts[w] case final n?)
          RoleHold(writers: w, rows: n, entries: entryCounts[w]!),
    ];
  }
}
