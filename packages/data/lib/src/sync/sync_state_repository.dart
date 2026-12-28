/// Device-local sync bookkeeping in the `sync_state` table.
library;

import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:drift/drift.dart';

import '../db/app_database.dart';

/// Keys of the `sync_state` table.
abstract final class SyncStateKeys {
  /// This device's id (UUID v4, minted on first use).
  static const String deviceId = 'device_id';

  /// The install nonce: a UUID v4 the app also keeps in a store no backup or
  /// transfer copies (the iOS Keychain or the Android Keystore), so a
  /// database copied onto another phone is recognised by the mismatch
  /// (apps/app_mobile/lib/core/install_check.dart).
  static const String installNonce = 'install_nonce';

  /// Clinic id this device replicates (set by `RemoteClinicLinker`).
  static const String linkedClinicId = 'linked_clinic_id';

  /// Member id of the signed-in user in the linked clinic.
  static const String linkedMemberId = 'linked_member_id';

  /// Supabase auth user id the link was made for, so a sign-in by another
  /// account is noticed (absent on links recorded by older builds; empty
  /// once an account signed in on such a link before it could be checked).
  static const String linkedUserId = 'linked_user_id';

  /// Every key of the clinic link, which a local wipe clears together.
  static const List<String> linkKeys = [
    linkedClinicId,
    linkedMemberId,
    linkedUserId,
    linkMode,
    linkedAt,
  ];

  /// How the link was made (`pushedLocal` or `adoptedRemote`).
  static const String linkMode = 'link_mode';

  /// When the link was made.
  static const String linkedAt = 'linked_at';

  /// Completion time of the last pull that started with no watermarks.
  static const String lastFullSyncAt = 'last_full_sync_at';

  /// Completion time of the last successful push.
  static const String lastPushAt = 'last_push_at';

  /// Completion time of the last successful pull.
  static const String lastPullAt = 'last_pull_at';

  /// When this device last upserted its `devices` heartbeat row.
  static const String lastHeartbeatAt = 'last_heartbeat_at';

  /// The earliest time recorded on changes confirmed since the last
  /// completed pull (`SentCopies.stamp`).
  static const String sentSince = 'sent_since';

  /// When the copies of sent changes were last cleared (`SentCopies.clear`).
  static const String sentClearedAt = 'sent_cleared_at';

  /// The acting member and its local role (`<member id>:<role>`) the last
  /// time the outbox entries held for a role were checked against them:
  /// `SyncAccess.releaseHolds` releases holds only when this changes
  /// (another member linked, or a pull brought the member's new role).
  static const String roleHoldCheck = 'role_hold_check';

  /// Prefix of the notes left by `SyncRepairService.discardLocalChange` on
  /// rows the server rejected that could not be replaced by a server copy
  /// (`rejected.<table>.<row id>`, JSON: error, statusCode, outboxId, at).
  static const String rejectedPrefix = 'rejected.';

  /// Rejected-row note key for [table] / [rowId].
  static String rejected(String table, String rowId) =>
      '$rejectedPrefix$table.$rowId';

  /// Watermark key for [table].
  static String watermark(String table) => 'watermark.$table';

  /// Prefix shared by every watermark key.
  static const String watermarkPrefix = 'watermark.';
}

/// Keyset position of a table pull: the server `updated_at` text exactly as
/// returned (microsecond precision) and the order key of the last row.
class SyncWatermark {
  /// Creates a watermark.
  const SyncWatermark(
    this.updatedAt, {
    this.lastKey,
    this.reachedAt,
    this.settled = false,
  });

  /// Server `updated_at` of the last applied row, verbatim.
  final String updatedAt;

  /// Order key (`id` or `setting_key`) of the last applied row.
  final String? lastKey;

  /// When this phone, by its own clock, first pulled up to here.
  final DateTime? reachedAt;

  /// Whether a pull long enough after [reachedAt] has looked just below this
  /// mark once more, so nothing can still turn up there
  /// (`TablePuller.lateWindow`).
  final bool settled;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'updatedAt': updatedAt,
    'lastKey': lastKey,
    'reachedAt': ?reachedAt?.toUtc().toIso8601String(),
    if (settled) 'settled': true,
  };

  /// Parses [toJson].
  factory SyncWatermark.fromJson(Map<String, Object?> json) => SyncWatermark(
    json['updatedAt'] as String,
    lastKey: json['lastKey'] as String?,
    reachedAt: DateTime.tryParse('${json['reachedAt']}'),
    settled: json['settled'] == true,
  );

  @override
  String toString() => 'SyncWatermark($updatedAt, $lastKey)';
}

/// Reads and writes `sync_state`.
abstract class SyncStateRepository {
  /// Raw value under [key], or null.
  Future<String?> read(String key);

  /// Writes [value] under [key] (null clears it; the row stays).
  Future<void> write(String key, String? value);

  /// Pull watermark of [table], or null before the first full pull.
  Future<SyncWatermark?> watermark(String table);

  /// Stores (or clears) the watermark of [table].
  Future<void> setWatermark(String table, SyncWatermark? watermark);

  /// Clears every watermark so the next pull is a full one.
  Future<void> resetWatermarks();

  /// Whether no table has a watermark yet.
  Future<bool> get hasNoWatermarks;

  /// The latest server time any watermark holds: the server clock as this
  /// phone last saw it, whatever its own clock says. Null before a pull.
  Future<DateTime?> latestServerTime();

  /// This device's id, minted and stored on first call.
  Future<String> ensureDeviceId();

  /// Clinic id this device is linked to, or null.
  Future<String?> linkedClinicId();

  /// Instant stored under [key], or null.
  Future<DateTime?> readInstant(String key);

  /// Stores an instant under [key].
  Future<void> writeInstant(String key, DateTime at);

  /// Every `rejected.*` note with a value, keyed by state key.
  Future<Map<String, Map<String, Object?>>> rejectedNotes();
}

/// Drift implementation of [SyncStateRepository].
class DriftSyncStateRepository extends DatabaseAccessor<AppDatabase>
    implements SyncStateRepository {
  /// Creates the repository over [db].
  DriftSyncStateRepository(super.db);

  $SyncStatesTable get _t => attachedDatabase.syncStates;

  @override
  Future<String?> read(String key) async {
    final row = await (select(
      _t,
    )..where((t) => t.stateKey.equals(key))).getSingleOrNull();
    return row?.value;
  }

  @override
  Future<void> write(String key, String? value) =>
      into(_t).insertOnConflictUpdate(
        SyncStatesCompanion.insert(
          stateKey: key,
          value: Value(value),
          updatedAt: DateTime.now().toUtc(),
        ),
      );

  @override
  Future<SyncWatermark?> watermark(String table) async {
    final raw = await read(SyncStateKeys.watermark(table));
    if (raw == null) return null;
    return SyncWatermark.fromJson(
      (jsonDecode(raw) as Map).cast<String, Object?>(),
    );
  }

  @override
  Future<void> setWatermark(String table, SyncWatermark? watermark) => write(
    SyncStateKeys.watermark(table),
    watermark == null ? null : jsonEncode(watermark.toJson()),
  );

  Future<List<SyncStateRow>> _watermarkRows() =>
      (select(_t)..where(
            (t) =>
                t.stateKey.like('${SyncStateKeys.watermarkPrefix}%') &
                t.value.isNotNull(),
          ))
          .get();

  @override
  Future<void> resetWatermarks() => transaction(() async {
    for (final row in await _watermarkRows()) {
      await write(row.stateKey, null);
    }
  });

  @override
  Future<bool> get hasNoWatermarks async => (await _watermarkRows()).isEmpty;

  @override
  Future<DateTime?> latestServerTime() async {
    DateTime? latest;
    for (final row in await _watermarkRows()) {
      final mark = SyncWatermark.fromJson(
        (jsonDecode(row.value!) as Map).cast<String, Object?>(),
      );
      final at = DateTime.tryParse(mark.updatedAt)?.toUtc();
      if (at != null && (latest == null || at.isAfter(latest))) latest = at;
    }
    return latest;
  }

  @override
  Future<String> ensureDeviceId() => transaction(() async {
    final existing = await read(SyncStateKeys.deviceId);
    if (existing != null) return existing;
    final id = newId();
    await write(SyncStateKeys.deviceId, id);
    return id;
  });

  @override
  Future<String?> linkedClinicId() => read(SyncStateKeys.linkedClinicId);

  @override
  Future<DateTime?> readInstant(String key) async {
    final raw = await read(key);
    return raw == null ? null : DateTime.parse(raw).toUtc();
  }

  @override
  Future<void> writeInstant(String key, DateTime at) =>
      write(key, at.toUtc().toIso8601String());

  @override
  Future<Map<String, Map<String, Object?>>> rejectedNotes() async {
    final rows =
        await (select(_t)..where(
              (t) =>
                  t.stateKey.like('${SyncStateKeys.rejectedPrefix}%') &
                  t.value.isNotNull(),
            ))
            .get();
    return {
      for (final r in rows)
        r.stateKey: (jsonDecode(r.value!) as Map).cast<String, Object?>(),
    };
  }
}
