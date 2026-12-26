import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart' show auditRepositoryProvider, databaseProvider;

/// Legacy keys of device-specific values that older builds kept in the
/// per-clinic `settings` table, which syncs between the clinic's phones.
/// Both now live in the device-local `sync_state` table
/// (`SyncStateKeys.deviceId`, [AppStateKeys.activeMemberId]); these are
/// read only to carry an older install over, and never written.
abstract final class AppSettingKeys {
  /// This device's id, before `sync_state` held it.
  static const String deviceId = 'device.id';

  /// The member the app acted as, before `sync_state` held it. Another
  /// phone of a synced clinic could overwrite it.
  static const String activeMemberId = 'session.activeMemberId';
}

/// Keys of the app's own device-local values in the `sync_state` table,
/// which never syncs (like `app.continue_offline`).
abstract final class AppStateKeys {
  /// Member id the app acts as on this device.
  static const String activeMemberId = 'app.active_member_id';

  /// This phone's app lock: on or off, fingerprint, timeout and the wrong
  /// PINs so far (`features/app_lock/app_lock_store.dart`). The PIN's check
  /// value is not here; it is in the device vault.
  static const String appLock = 'app.lock';
}

/// Who the app is acting as on this device. [clinicId] is null until the
/// first-run onboarding has created a clinic.
@immutable
class AppSession {
  /// Creates a session.
  const AppSession({required this.deviceId, this.clinicId, this.memberId});

  /// Device id, kept in the device-local `sync_state` table
  /// (`SyncStateKeys.deviceId`) from the first run.
  final String deviceId;

  /// Current clinic, or null on a fresh install.
  final String? clinicId;

  /// Member performing writes, or null when no clinic exists yet.
  final String? memberId;

  /// Whether onboarding has completed.
  bool get hasClinic => clinicId != null && clinicId!.isNotEmpty;

  /// Actor for repository writes; throws when onboarding is incomplete.
  ActorContext get actor {
    if (!hasClinic || memberId == null) {
      throw StateError('No clinic on this device yet; complete onboarding');
    }
    return ActorContext(
      clinicId: clinicId!,
      actorId: memberId!,
      deviceId: deviceId,
    );
  }

  /// Returns a copy with the given fields replaced.
  AppSession copyWith({String? clinicId, String? memberId}) => AppSession(
    deviceId: deviceId,
    clinicId: clinicId ?? this.clinicId,
    memberId: memberId ?? this.memberId,
  );

  @override
  String toString() =>
      'AppSession(clinic: $clinicId, member: $memberId, device: $deviceId)';
}

/// Lists every clinic row in the local store (a device normally holds one).
Future<List<Clinic>> listLocalClinics(AppDatabase db) =>
    db.select(db.clinics).get();

/// Resolves the session for this device from the local database: the first
/// clinic, this device's id and the member it acts as
/// ([resolveActiveMemberId]).
///
/// The device id lives in the device-local `sync_state` table
/// (`SyncStateKeys.deviceId`); the clinic-scoped `device.id` setting is read
/// as a fallback for installs that predate `sync_state` and is no longer
/// written, because that setting syncs between devices.
Future<AppSession> bootstrapSession(AppDatabase db) async {
  const log = Logger('session');
  final syncState = DriftSyncStateRepository(db);
  final clinics = await listLocalClinics(db);
  if (clinics.isEmpty) {
    log.info('no clinic yet; first run');
    return AppSession(deviceId: await syncState.ensureDeviceId());
  }
  final clinic = clinics.first;
  final repo = DriftClinicRepository(db);
  var deviceId = await syncState.read(SyncStateKeys.deviceId);
  if (deviceId == null || deviceId.isEmpty) {
    deviceId = decodeStringSetting(
      await repo.getSetting(clinic.id, AppSettingKeys.deviceId),
    );
    if (deviceId == null || deviceId.isEmpty) deviceId = newId();
    await syncState.write(SyncStateKeys.deviceId, deviceId);
  }
  final memberId = await resolveActiveMemberId(
    clinicId: clinic.id,
    deviceId: deviceId,
    members: await repo.members(clinic.id),
    syncState: syncState,
    audit: DriftAuditRepository(db),
  );
  return AppSession(
    deviceId: deviceId,
    clinicId: clinic.id,
    memberId: memberId,
  );
}

/// The member [deviceId] acts as in [clinicId], from [members] (the
/// clinic's active members): the choice stored on this device; else this
/// device's own last choice under an older build; else the member its
/// clinic link was made for; else the owner dentist; else the first member.
///
/// Older builds kept the choice in the clinic setting
/// `session.activeMemberId`, which syncs, so its current value may be
/// another phone's. This device's own writes of it are in its audit log
/// (audit events never leave the phone, and pulled settings carry none), so
/// on an install that has never stored a choice here the newest of them is
/// carried over into `sync_state`. Once a choice is stored, later ones come
/// only from activation and switching, so a choice that goes stale (the
/// member left) falls back to the linked member, never to the old setting.
Future<String?> resolveActiveMemberId({
  required String clinicId,
  required String deviceId,
  required List<ClinicMember> members,
  required SyncStateRepository syncState,
  required AuditRepository audit,
}) async {
  bool current(String? id) => id != null && members.any((m) => m.id == id);
  final chosen = await syncState.read(AppStateKeys.activeMemberId);
  if (current(chosen)) return chosen;
  if (chosen == null) {
    final own = await _ownLegacyChoice(audit, clinicId, deviceId);
    if (current(own)) {
      await syncState.write(AppStateKeys.activeMemberId, own);
      return own;
    }
  }
  if (await syncState.read(SyncStateKeys.linkedClinicId) == clinicId) {
    final linked = await syncState.read(SyncStateKeys.linkedMemberId);
    if (current(linked)) return linked;
  }
  for (final m in members) {
    if (m.role == ClinicRole.ownerDentist) return m.id;
  }
  return members.isEmpty ? null : members.first.id;
}

/// The member named by [deviceId]'s newest audited write of the legacy
/// `session.activeMemberId` setting, or null.
Future<String?> _ownLegacyChoice(
  AuditRepository audit,
  String clinicId,
  String deviceId,
) async {
  final events = await audit.forEntity(
    clinicId,
    'Setting',
    '$clinicId:${AppSettingKeys.activeMemberId}',
  );
  for (final e in events.reversed) {
    if (e.deviceId != deviceId || e.action != AuditAction.settingsChange) {
      continue;
    }
    final value = e.after?['value'];
    return value is String ? decodeStringSetting(value) : null;
  }
  return null;
}

/// Encodes a plain string for the JSON-valued settings table.
String encodeStringSetting(String value) => jsonEncode(value);

/// Decodes a string setting; null or malformed input yields null.
String? decodeStringSetting(String? json) {
  if (json == null) return null;
  try {
    final decoded = jsonDecode(json);
    return decoded is String ? decoded : null;
  } on FormatException {
    return null;
  }
}

/// Initial session resolved in `main` before the widget tree is built;
/// overridden there and in tests.
final Provider<AppSession> initialSessionProvider = Provider<AppSession>(
  (ref) => throw UnimplementedError(
    'initialSessionProvider must be overridden with bootstrapSession()',
  ),
);

/// Mutable session state: updated when onboarding completes and when the
/// active member is switched.
final NotifierProvider<AppSessionNotifier, AppSession> appSessionProvider =
    NotifierProvider<AppSessionNotifier, AppSession>(AppSessionNotifier.new);

/// Holds the [AppSession] and persists changes to it, in the device-local
/// `sync_state` table only: the member one phone acts as never changes
/// another phone's.
class AppSessionNotifier extends Notifier<AppSession> {
  @override
  AppSession build() => ref.watch(initialSessionProvider);

  DriftSyncStateRepository get _syncState =>
      DriftSyncStateRepository(ref.read(databaseProvider));

  /// Marks onboarding (or adopting a clinic) complete: persists the device
  /// id and the member this device acts as, and records the start of that
  /// member's session in the audit log.
  Future<void> activate({
    required String clinicId,
    required String memberId,
  }) async {
    final syncState = _syncState;
    if (await syncState.read(SyncStateKeys.deviceId) == null) {
      await syncState.write(SyncStateKeys.deviceId, state.deviceId);
    }
    await syncState.write(AppStateKeys.activeMemberId, memberId);
    final next = state.copyWith(clinicId: clinicId, memberId: memberId);
    await _recordActing(next.actor, previous: null);
    state = next;
  }

  /// Forgets the clinic and member (the local store was wiped); the device
  /// id is kept.
  void reset() => state = AppSession(deviceId: state.deviceId);

  /// Switches the member this device acts as, persists the choice on this
  /// device and records the switch in the audit log.
  Future<void> switchMember({required String memberId}) async {
    final previous = state.memberId;
    await _syncState.write(AppStateKeys.activeMemberId, memberId);
    final next = state.copyWith(memberId: memberId);
    await _recordActing(next.actor, previous: previous);
    state = next;
  }

  /// A `login` event: [actor] starts acting on this device, after
  /// [previous] (null on activation). Audit events stay on the device.
  Future<void> _recordActing(ActorContext actor, {required String? previous}) =>
      ref
          .read(auditRepositoryProvider)
          .append(
            actor,
            action: AuditAction.login,
            entityType: 'ClinicMember',
            entityId: actor.actorId,
            before: previous == null ? null : {'memberId': previous},
            after: {'memberId': actor.actorId},
          );
}
