part of 'sync_pusher.dart';

/// Holding back what the server refused: quarantine of poison rows with
/// the rows that depend on them, and the refusals by row-level security
/// that are about the account rather than the rows
/// (packages/data/README.md, "Quarantine and repair" and "Refusals by
/// row-level security").
extension _Holds on OutboxPusher {
  /// A refusal by row-level security of a push to [table]: asks [access]
  /// what it means. The account is no longer an active member: throws
  /// [SyncFailureKind.noAccess], with nothing quarantined and every entry
  /// still pending. Its role may not write the table: every pending entry
  /// of the table is held for an account whose role may (`awaitingRole`),
  /// the rest of the table is skipped in this pass (no row of it can be
  /// accepted) and true is returned. Otherwise false: the refusal is about
  /// the rows, which the caller quarantines.
  ///
  /// Rows held for a role block nothing: the only local foreign key into a
  /// restricted table is `clinic_id` -> `clinics`, whose row the server
  /// holds for every linked clinic, and a billing row's billing children
  /// are held with it for the same roles.
  Future<bool> _heldForAccount(
    SyncTable table,
    SyncFailure failure,
    Map<String, List<OutboxEntry>> entries,
    _PassCounters counters,
  ) async {
    final check = access;
    if (check == null || !failure.isAccessRefusal) return false;
    switch (await check.verdictFor(table)) {
      case AccessVerdict.rowsRefused:
        return false;
      case AccessVerdict.notAMember:
        OutboxPusher._log.warning(
          '${table.name}: refused, and the account is no longer an active '
          'member of the clinic; push stopped, nothing quarantined',
        );
        throw SyncAccess.noAccess(table: table.name, cause: failure.cause);
      case AccessVerdict.wrongRole:
        final server = failure.serverMessage;
        final held = await outbox.holdForRole(
          clinicId,
          table.name,
          error: server == null
              ? failure.message
              : '${failure.message}: $server',
          statusCode: failure.statusCode,
        );
        // Every row of the table waits; what was accepted earlier in this
        // pass (only if the role changed mid-push) is simply sent again.
        entries.clear();
        counters.awaitingRole += held;
        await check.noteHeld();
        OutboxPusher._log.warning(
          '${table.name}: $held entries held for ${table.writers.name} roles',
        );
        return true;
    }
  }

  /// Holds every outbox entry of ([table], [rowId]) as quarantined, then
  /// blocks the pending entries of rows that reference it.
  Future<void> _quarantine(
    SyncTable table,
    String rowId,
    SyncFailure failure,
    Map<String, Map<String, List<OutboxEntry>>> byTable,
    _PassCounters counters,
  ) async {
    final inPass = byTable[table.name]?.remove(rowId) ?? const [];
    final all = {
      for (final e in inPass) e.id: e,
      for (final e in await outbox.unackedForRow(table.name, rowId)) e.id: e,
    };
    final sorted = all.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final rootId = sorted.first.id;
    final server = failure.serverMessage;
    await outbox.quarantine(
      all.keys,
      error: server == null ? failure.message : '${failure.message}: $server',
      statusCode: failure.statusCode,
    );
    counters.quarantined++;
    OutboxPusher._log.warning(
      '${table.name}: row quarantined (${failure.message}, '
      'status ${failure.statusCode})',
    );
    await _blockDependants(table.name, rowId, rootId, byTable, counters);
  }

  /// Marks the pending entries of rows that reference ([parentTable],
  /// [parentRowId]) through a foreign key as blocked by [rootId], then
  /// recurses into those rows.
  Future<void> _blockDependants(
    String parentTable,
    String parentRowId,
    String rootId,
    Map<String, Map<String, List<OutboxEntry>>> byTable,
    _PassCounters counters,
  ) async {
    final children = (await _foreignKeyChildren())[parentTable];
    if (children == null) return;
    for (final (childTable, column) in children) {
      final table = syncTablesByName[childTable];
      if (table == null) continue;
      final pending = await outbox.pendingForTable(clinicId, childTable);
      if (pending.isEmpty) continue;
      final byRow = <String, List<OutboxEntry>>{};
      for (final e in pending) {
        byRow.putIfAbsent(e.rowId, () => []).add(e);
      }
      final codec = SyncRowCodec(_tableInfo(childTable));
      final rows = await _loadRows(table, codec, byRow.keys.toList());
      for (final row in rows) {
        if ('${row[column]}' != parentRowId) continue;
        final childRowId = table.rowIdOf(row);
        final ids = [for (final e in byRow[childRowId]!) e.id];
        await outbox.block(ids, parentId: rootId);
        counters.blocked += ids.length;
        byTable[childTable]?.remove(childRowId);
        await _blockDependants(
          childTable,
          childRowId,
          rootId,
          byTable,
          counters,
        );
      }
    }
  }

  /// `parent table -> [(child table, referencing column)]` for every synced
  /// table, from SQLite's own foreign-key metadata. Only references to a
  /// parent's `id` are followed (every synced FK is one).
  Future<Map<String, List<(String, String)>>> _foreignKeyChildren() async {
    final cached = _fkChildren;
    if (cached != null) return cached;
    final out = <String, List<(String, String)>>{};
    for (final table in syncTables) {
      final rows = await db
          .customSelect('PRAGMA foreign_key_list("${table.name}")')
          .get();
      for (final r in rows) {
        final parent = r.read<String>('table');
        final to = r.readNullable<String>('to');
        if (to != null && to != 'id') continue;
        out.putIfAbsent(parent, () => []).add((
          table.name,
          r.read<String>('from'),
        ));
      }
    }
    return _fkChildren = out;
  }
}

class _PassCounters {
  int quarantined = 0;
  int blocked = 0;
  int awaitingRole = 0;
}
