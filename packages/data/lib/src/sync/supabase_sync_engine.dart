/// [SyncEngine] backed by Supabase PostgREST: outbox push, watermark pull.
library;

import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:supabase/supabase.dart';

import '../db/app_database.dart';
import '../db/settings_codec.dart';
import '../repositories/actor_context.dart';
import '../repositories/audit_repository.dart';
import '../repositories/drift/drift_audit_repository.dart';
import '../repositories/drift/drift_clinic_repository.dart';
import 'async_mutex.dart';
import 'device_heartbeat.dart';
import 'outbox_repository.dart';
import 'patient_number_repair.dart';
import 'row_codec.dart';
import 'sent_copies.dart';
import 'sync_access.dart';
import 'sync_engine.dart';
import 'sync_errors.dart';
import 'sync_puller.dart';
import 'sync_pusher.dart';
import 'sync_repair_service.dart';
import 'sync_state_repository.dart';

/// Returns the current access token, or null when signed out.
typedef AccessTokenProvider = Future<String?> Function();

/// Replicates one clinic's local store with a Supabase project.
///
/// * [pushPending] drains `sync_outbox` in foreign-key order as PostgREST
///   upserts (see `OutboxPusher`).
/// * [pullSince] fetches rows with `updated_at` above each table's watermark
///   and applies them under the per-table conflict policy (`TablePuller`).
/// * Push and pull share one mutex, so concurrent calls serialise.
/// * Nothing runs while [accessTokenProvider] returns null (signed out) or
///   the device is not linked to [clinicId] (`RemoteClinicLinker`).
/// * A row the server rejects for good is quarantined (with the rows that
///   depend on it blocked) and the push carries on; [repair] lists and
///   resolves those rows. [SyncState.quarantinedCount] mirrors them.
/// * A refusal by row-level security is put to the server first
///   (`SyncAccess`): it stops the push for an account that is no longer a
///   member ([SyncState.accessLost]) and holds a billing or owner-only
///   table for a role the account lacks (`OutboxRepository.roleHolds`).
/// * After a completed pull the copies of changes the server confirmed 30
///   days ago or earlier are cleared from `sync_outbox` (`SentCopies`).
/// * After a successful push the device heartbeat (`devices` row) is
///   refreshed at most once per [heartbeatInterval] when [deviceInfo] is
///   given.
///
/// The engine does no sign-in: the app owns auth and builds the
/// [SupabaseClient] (with `accessToken:` or Supabase auth); only
/// `client.from(...)` is used here. Logs carry table names, counts and
/// error classes, never row contents.
class SupabaseSyncEngine implements SyncEngine {
  /// Creates the engine. [sleep] and [backoff] are injectable for tests.
  SupabaseSyncEngine({
    required this.client,
    required this.db,
    required this.clinicId,
    required this.accessTokenProvider,
    OutboxRepository? outbox,
    SyncStateRepository? syncState,
    BackoffPolicy backoff = const BackoffPolicy(),
    Future<void> Function(Duration)? sleep,
    int pushBatchSize = 200,
    int pullPageSize = 1000,
    this.requireLink = true,
    DateTime Function()? clock,
    this.deviceInfo,
    this.heartbeatInterval = const Duration(minutes: 15),
    this.includeServerAudit = false,
    this.sessionUserId,
    AuditRepository? audit,
  }) : outbox = outbox ?? DriftOutboxRepository(db),
       syncState = syncState ?? DriftSyncStateRepository(db),
       _clock = clock ?? _utcNow {
    final access = SyncAccess(
      client: client,
      db: db,
      clinicId: clinicId,
      outbox: this.outbox,
      syncState: this.syncState,
      sessionUserId: sessionUserId,
    );
    _sentCopies = SentCopies(
      outbox: this.outbox,
      syncState: this.syncState,
      clinicId: clinicId,
      clock: _clock,
    );
    _pusher = OutboxPusher(
      db: db,
      outbox: this.outbox,
      client: client,
      clinicId: clinicId,
      backoff: backoff,
      batchSize: pushBatchSize,
      sleep: sleep,
      authorized: _accountMatches,
      access: access,
      stamp: _sentCopies.stamp,
    );
    _puller = TablePuller(
      db: db,
      client: client,
      syncState: this.syncState,
      outbox: this.outbox,
      clinicId: clinicId,
      pageSize: pullPageSize,
      includeServerAuthored: includeServerAudit,
      clock: _clock,
      numberRepair: PatientNumberRepair(
        db,
        syncState: this.syncState,
        outbox: this.outbox,
        retryHeld: (id) => repair.retry(id),
      ),
    );
    final info = deviceInfo;
    _heartbeat = info == null
        ? null
        : DeviceHeartbeat(
            client: client,
            syncState: this.syncState,
            clinicId: clinicId,
            info: info,
            interval: heartbeatInterval,
            clock: _clock,
          );
    repair = SyncRepairService(
      db: db,
      client: client,
      clinicId: clinicId,
      outbox: this.outbox,
      syncState: this.syncState,
      audit: audit ?? DriftAuditRepository(db),
      access: access,
      clock: _clock,
    );
    _controller = StreamController<SyncState>.broadcast(
      onListen: () => _controller.add(_current),
    );
    _pendingSub = this.outbox.watchPendingCount(clinicId).listen((n) {
      _emit(_current.copyWith(pendingCount: n));
    });
    _heldSub = this.outbox.watchHeldCount(clinicId).listen((n) {
      _emit(_current.copyWith(quarantinedCount: n));
    });
  }

  static const Logger _log = Logger('SupabaseSyncEngine');

  static DateTime _utcNow() => DateTime.now().toUtc();

  /// Supabase client; only its REST interface is used.
  final SupabaseClient client;

  /// Local database.
  final AppDatabase db;

  /// Clinic replicated by this device.
  final String clinicId;

  /// Supplies the session token; null pauses the engine.
  final AccessTokenProvider accessTokenProvider;

  /// Outbox.
  final OutboxRepository outbox;

  /// Watermarks, device id and clinic link.
  final SyncStateRepository syncState;

  /// Whether a recorded clinic link is required before any network call.
  final bool requireLink;

  /// What the heartbeat reports about this install; null disables it.
  final DeviceInfo? deviceInfo;

  /// Minimum gap between two heartbeats.
  final Duration heartbeatInterval;

  /// The signed-in auth user's id (null when signed out), checked against
  /// the account the clinic link was made for (`SyncStateKeys.linkedUserId`)
  /// before a push or pull starts and before every push request, so a
  /// sign-out or an account change mid-sync sends nothing under the wrong
  /// account. Null: no check (tests, links from older builds).
  final String? Function()? sessionUserId;

  /// Whether pulls of `audit_events` include the rows the server wrote
  /// itself (off by default; see `SyncTable.skipServerAuthored`).
  final bool includeServerAudit;

  /// Lists, retries and discards quarantined rows.
  late final SyncRepairService repair;

  final DateTime Function() _clock;
  final AsyncMutex _lock = AsyncMutex();
  late final SentCopies _sentCopies;
  late final OutboxPusher _pusher;
  late final TablePuller _puller;
  late final DeviceHeartbeat? _heartbeat;
  late final StreamController<SyncState> _controller;
  StreamSubscription<int>? _pendingSub;
  StreamSubscription<int>? _heldSub;
  SyncState _current = const SyncState();
  bool _disposed = false;

  @override
  SyncState get current => _current;

  @override
  Stream<SyncState> get state => _controller.stream;

  /// Last push report, for diagnostics screens.
  PushReport? lastPushReport;

  /// Last pull report, for diagnostics screens.
  PullReport? lastPullReport;

  /// Heartbeats written so far (diagnostics and tests).
  int get heartbeats => _heartbeat?.beats ?? 0;

  void _emit(SyncState next) {
    _current = next;
    if (!_disposed) _controller.add(next);
  }

  /// Checks token and link; emits the reason and returns false when the
  /// engine must stay idle.
  Future<bool> _ready() async {
    final token = await accessTokenProvider();
    if (token == null || token.isEmpty) {
      return _idleBecause(SyncStatus.offline, 'signed out');
    }
    _runUser = null;
    if (!await _accountMatches()) {
      return _idleBecause(
        SyncStatus.error,
        'signed in with another account than the clinic link',
      );
    }
    _runUser = sessionUserId?.call();
    if (requireLink && await syncState.linkedClinicId() != clinicId) {
      return _idleBecause(
        SyncStatus.error,
        'clinic not linked to the server (run RemoteClinicLinker)',
      );
    }
    return true;
  }

  /// Reports why the engine stays idle (no earlier access loss with it).
  bool _idleBecause(SyncStatus status, String error) {
    _emit(_current.copyWith(status: status, error: error, accessLost: false));
    return false;
  }

  /// The account [_ready] found signed in for the run in progress.
  String? _runUser;

  /// Whether the signed-in account is the one the link was made for and,
  /// within a run, the one the run started with (true when there is
  /// nothing to compare). A link recorded by an older build names no
  /// account; the run's own account still pins it.
  Future<bool> _accountMatches() async {
    final current = sessionUserId;
    if (current == null) return true;
    final user = current();
    if (user == null || user.isEmpty) return false;
    final pinned = _runUser;
    if (pinned != null && pinned != user) return false;
    final linked = await syncState.read(SyncStateKeys.linkedUserId);
    return linked == null || linked == user;
  }

  Future<void> _guarded(SyncStatus busy, Future<void> Function() body) async {
    if (!await _ready()) return;
    _emit(_current.copyWith(status: busy, clearError: true));
    try {
      await body();
      _emit(_current.copyWith(status: SyncStatus.idle, clearError: true));
    } on SyncFailure catch (f) {
      _log.warning('${busy.name} stopped: ${f.message}');
      final lost = f.kind == SyncFailureKind.noAccess;
      _emit(
        _current.copyWith(
          status: f.kind == SyncFailureKind.rejected || lost
              ? SyncStatus.error
              : SyncStatus.offline,
          error: f.kind == SyncFailureKind.notReady
              ? '${f.message} (sign in again)'
              : f.message,
          accessLost: lost,
        ),
      );
    } catch (e, st) {
      _log.error('${busy.name} failed: ${e.runtimeType}', stackTrace: st);
      _emit(
        _current.copyWith(status: SyncStatus.error, error: '${e.runtimeType}'),
      );
    }
  }

  Future<void> _push() async {
    final report = lastPushReport = await _pusher.push();
    if (report.rowsQuarantined > 0) {
      _log.warning(
        '${report.rowsQuarantined} rows quarantined, '
        '${report.entriesBlocked} entries blocked; see repair',
      );
    }
    if (report.entriesAwaitingRole > 0) {
      _log.warning('${report.entriesAwaitingRole} entries held for a role');
    }
    final at = _clock();
    await syncState.writeInstant(SyncStateKeys.lastPushAt, at);
    _emit(_current.copyWith(lastPushedAt: at));
    await _heartbeat?.beat();
  }

  Future<void> _pull(DateTime? since) async {
    lastPullReport = await _puller.pullAll(since: since);
    final at = _clock();
    await syncState.writeInstant(SyncStateKeys.lastPullAt, at);
    _emit(_current.copyWith(lastPulledAt: at));
    await _publishPrimaryDevice();
    await _clearSentCopies();
  }

  /// Housekeeping after a completed pull (`SentCopies`). A failure is logged
  /// and never fails the pull; the next one tries again.
  Future<void> _clearSentCopies() async {
    try {
      await _sentCopies.settle();
      await _sentCopies.clear();
    } on Object catch (e) {
      _log.warning('sent copies not cleared: ${e.runtimeType}');
    }
  }

  /// After a completed pull the creating phone records the clinic's
  /// primary device when the server holds none: it claims a role nobody
  /// recorded, or queues one an older build only seeded
  /// (`publishPrimaryDevice`, README.md "Numbering"). When the server
  /// already holds one, that one wins: a seeded value that survived the
  /// pull (this phone's clock ran ahead of the server's) is replaced by it.
  /// Asks the server only while a write is due, so once the role is
  /// recorded this is a local check. A failure is logged and never fails
  /// the pull; the next pull tries again.
  Future<void> _publishPrimaryDevice() async {
    try {
      final deviceId = await syncState.read(SyncStateKeys.deviceId);
      if (deviceId == null || deviceId.isEmpty) return;
      final member = await syncState.read(SyncStateKeys.linkedMemberId);
      final ctx = ActorContext(
        clinicId: clinicId,
        actorId: member == null || member.isEmpty ? 'system' : member,
        deviceId: deviceId,
      );
      final clinics = DriftClinicRepository(db);
      if (!await clinics.wouldPublishPrimaryDevice(ctx)) return;
      final rows = await client
          .from('settings')
          .select('value_json,updated_at')
          .eq('clinic_id', clinicId)
          .eq('setting_key', SettingKeys.primaryDeviceId)
          .limit(1);
      if (rows.isEmpty) {
        if (await clinics.publishPrimaryDevice(ctx)) {
          _log.info('primary device setting queued for the server');
        }
        return;
      }
      final value = rows.first['value_json'];
      final server = value is String ? value : null;
      if (server == null || server == await clinics.primaryDeviceId(clinicId)) {
        return;
      }
      await clinics.acceptPrimaryDevice(
        clinicId,
        server,
        updatedAt: parseInstant('${rows.first['updated_at']}'),
      );
      _log.info('primary device taken from the server');
    } on Object catch (e) {
      _log.warning('primary device check failed: ${e.runtimeType}');
    }
  }

  @override
  Future<void> pushPending() =>
      _lock.synchronized(() => _guarded(SyncStatus.pushing, _push));

  @override
  Future<void> pullSince(DateTime? since) => _lock.synchronized(
    () => _guarded(SyncStatus.pulling, () => _pull(since)),
  );

  /// Push then pull under one lock; what the scheduler runs.
  Future<void> syncNow() => _lock.synchronized(() async {
    await _guarded(SyncStatus.pushing, _push);
    if (_current.status != SyncStatus.idle) return;
    await _guarded(SyncStatus.pulling, () => _pull(null));
  });

  /// Clears every watermark so the next pull is a full one (idempotent
  /// locally: existing rows are kept or overwritten per policy).
  Future<void> resetWatermarks() =>
      _lock.synchronized(syncState.resetWatermarks);

  /// Restores the last stored push/pull times into [current] (call once
  /// after construction so banners show the real last sync).
  Future<void> restoreLastSyncTimes() async {
    final pushed = await syncState.readInstant(SyncStateKeys.lastPushAt);
    final pulled = await syncState.readInstant(SyncStateKeys.lastPullAt);
    _emit(_current.copyWith(lastPushedAt: pushed, lastPulledAt: pulled));
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _pendingSub?.cancel();
    await _heldSub?.cancel();
    await _controller.close();
  }
}
