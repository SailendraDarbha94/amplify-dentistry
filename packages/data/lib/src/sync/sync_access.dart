/// What the server lets the signed-in account write in one clinic: asked
/// when a push is refused by row-level security (`42501`), and used to
/// release the rows held for a role once the clinic link names a member
/// whose role may write them (packages/data/README.md, "Refusals by
/// row-level security").
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:drift/drift.dart';
import 'package:supabase/supabase.dart';

import '../db/app_database.dart';
import 'outbox_repository.dart';
import 'sync_errors.dart';
import 'sync_state_repository.dart';
import 'sync_tables.dart';

/// The signed-in account's membership in the clinic as the server reports
/// it.
class ServerMembership {
  /// An active membership. [role] is null when the server's role name is
  /// unknown here, or when the account's own row could not be told apart
  /// (no account id and no linked member to ask for).
  const ServerMembership.active({this.memberId, this.role}) : isActive = true;

  /// No active membership: unlinked, deactivated, or never a member.
  const ServerMembership.none()
    : isActive = false,
      memberId = null,
      role = null;

  /// Whether the account is an active member of the clinic.
  final bool isActive;

  /// The account's `clinic_members.id`, when active.
  final String? memberId;

  /// The account's role, when active and known.
  final ClinicRole? role;

  @override
  String toString() => isActive
      ? 'ServerMembership(active, ${role?.name ?? 'role unknown'})'
      : 'ServerMembership(none)';
}

/// What a refusal by row-level security of a push to one table means.
enum AccessVerdict {
  /// The account is no longer an active member of the clinic: the push
  /// stops with every entry still pending, and the app checks the link.
  notAMember,

  /// The account is a member whose role may not write the table: its
  /// entries are held for an account whose role may (`awaitingRole`).
  wrongRole,

  /// The account may write the table, or the server could not say: the
  /// refusal is about the rows, which are quarantined like any rejection.
  rowsRefused,
}

/// The member the clinic link names and its role in the local
/// `clinic_members` row (null when the row or its role is unknown here).
typedef ActingMember = ({String memberId, ClinicRole? role});

/// Classifies refusals by row-level security and releases role holds.
///
/// The member policies only ask for an active membership and the billing
/// and owner policies for a role (`SyncTable.writers`), so a `42501` on a
/// push is about the account unless the server still lists it as a member
/// whose role may write the table. [verdictFor] asks once per push (one
/// GET of the account's own `clinic_members` row, which row-level security
/// hides from an account that is not an active member).
class SyncAccess {
  /// Creates the check. [sessionUserId] names the signed-in auth account
  /// (the engine's own callback); without it the linked member's row is
  /// asked for instead.
  SyncAccess({
    required this.client,
    required this.db,
    required this.clinicId,
    required this.outbox,
    required this.syncState,
    this.sessionUserId,
  });

  static const Logger _log = Logger('SyncAccess');

  /// Supabase client (REST only).
  final SupabaseClient client;

  /// Local database (the acting member's local row).
  final AppDatabase db;

  /// Clinic replicated by this device.
  final String clinicId;

  /// Outbox holding the role holds.
  final OutboxRepository outbox;

  /// Clinic link and the role-hold check note.
  final SyncStateRepository syncState;

  /// The signed-in auth account's id, or null.
  final String? Function()? sessionUserId;

  Future<ServerMembership?>? _asked;

  /// The failure that stops a push under an account the server no longer
  /// lists as an active member of the clinic.
  static SyncFailure noAccess({String? table, Object? cause}) => SyncFailure(
    SyncFailureKind.noAccess,
    'this account can no longer sync this clinic '
    '(the server lists it as no active member)',
    table: table,
    statusCode: 403,
    cause: cause,
  );

  /// Forgets the membership asked during the previous push.
  void reset() => _asked = null;

  /// The verdict for a refusal by row-level security of a push to
  /// [table], asking the server at most once until [reset]. Throws a
  /// [SyncFailure] when the server cannot be asked (offline, session
  /// expired): the push then stops with the entries still pending.
  Future<AccessVerdict> verdictFor(SyncTable table) async {
    final membership = await (_asked ??= serverMembership());
    if (membership == null) return AccessVerdict.rowsRefused;
    if (!membership.isActive) return AccessVerdict.notAMember;
    final role = membership.role;
    if (!table.writers.isRestricted || role == null) {
      return AccessVerdict.rowsRefused;
    }
    return table.writers.admits(role)
        ? AccessVerdict.rowsRefused
        : AccessVerdict.wrongRole;
  }

  /// The account's membership as the server reports it now, or null when
  /// the server rejected the query itself (the membership is then
  /// unknown). Asks for the signed-in account's row, else the linked
  /// member's, else any row of the clinic (visible only to a member).
  /// Throws a [SyncFailure] for a transient failure or an expired session.
  Future<ServerMembership?> serverMembership() async {
    final user = sessionUserId?.call();
    final member = await syncState.read(SyncStateKeys.linkedMemberId);
    final byUser = user != null && user.isNotEmpty;
    final byMember = !byUser && member != null && member.isNotEmpty;
    try {
      var query = client
          .from('clinic_members')
          .select('id,role')
          .eq('clinic_id', clinicId)
          .eq('is_active', true);
      if (byUser) {
        query = query.eq('user_id', user);
      } else if (byMember) {
        query = query.eq('id', member);
      }
      final rows = await query.limit(1);
      if (rows.isEmpty) return const ServerMembership.none();
      return ServerMembership.active(
        memberId: '${rows.first['id']}',
        role: byUser || byMember ? _role('${rows.first['role']}') : null,
      );
    } catch (e) {
      final failure = classifySyncError(e, table: 'clinic_members');
      if (!failure.isPermanent) throw failure;
      _log.warning('membership check rejected: ${failure.message}');
      return null;
    }
  }

  /// The member the clinic link names, with its local role.
  Future<ActingMember?> actingMember() async {
    final member = await syncState.read(SyncStateKeys.linkedMemberId);
    if (member == null || member.isEmpty) return null;
    final row = await db
        .customSelect(
          'SELECT role FROM clinic_members WHERE id = ?',
          variables: [Variable.withString(member)],
        )
        .getSingleOrNull();
    final role = row?.readNullable<String>('role');
    return (memberId: member, role: role == null ? null : _role(role));
  }

  /// Notes the acting member and its local role after entries were held
  /// for a role, so [releaseHolds] waits for either to change.
  Future<void> noteHeld() async {
    final acting = await actingMember();
    await syncState.write(
      SyncStateKeys.roleHoldCheck,
      acting == null ? null : _note(acting),
    );
  }

  /// Run before each push: returns the entries held for a role to
  /// `pending` when the clinic link now names a member whose local role
  /// may write their tables. Looked at only when the acting member or its
  /// local role changed since the entries were held or last looked at
  /// (another account linked, or a pull brought the member's new role), so
  /// a member whose local role disagrees with the server's is refused once
  /// rather than on every push. Returns how many entries were released.
  Future<int> releaseHolds() async {
    final holds = await outbox.roleHolds(clinicId);
    if (holds.isEmpty) return 0;
    final acting = await actingMember();
    if (acting == null) return 0;
    final note = _note(acting);
    if (await syncState.read(SyncStateKeys.roleHoldCheck) == note) return 0;
    await syncState.write(SyncStateKeys.roleHoldCheck, note);
    final role = acting.role;
    if (role == null) return 0;
    final tables = [
      for (final h in holds)
        if (h.writers.admits(role)) ...h.writers.tables,
    ];
    final released = await outbox.releaseRoleHolds(clinicId, tables);
    if (released > 0) {
      _log.info('$released entries held for a role released (${role.name})');
    }
    return released;
  }

  /// Throws unless the signed-in account may sync every table in
  /// [tables]: [SyncFailureKind.noAccess] when the server lists it as no
  /// active member, a rejection naming who may when its role may not write
  /// one of them (or the role cannot be told), and a transient failure
  /// when the server cannot be asked. Guards
  /// `SyncRepairService.discardLocalChange`, which looks up the server's
  /// copy of each row: row-level security hides the rows from such an
  /// account, so every row would look absent and be marked rejected for
  /// good.
  Future<void> requireWriteAccess(Iterable<String> tables) async {
    final membership = await serverMembership();
    if (membership == null) {
      throw const SyncFailure(
        SyncFailureKind.rejected,
        'could not check this account against the clinic',
        table: 'clinic_members',
      );
    }
    if (!membership.isActive) throw noAccess(table: 'clinic_members');
    final role = membership.role;
    for (final name in tables) {
      final writers = syncTablesByName[name]?.writers ?? SyncWriters.members;
      if (!writers.isRestricted) continue;
      if (role == null || !writers.admits(role)) {
        throw SyncFailure(
          SyncFailureKind.rejected,
          'only ${_who(writers)} account may change these $name rows',
          table: name,
          statusCode: 403,
        );
      }
    }
  }

  static String _note(ActingMember m) => '${m.memberId}:${m.role?.name ?? ''}';

  static ClinicRole? _role(String name) => ClinicRole.values.asNameMap()[name];

  static String _who(SyncWriters writers) => switch (writers) {
    SyncWriters.members => 'a member',
    SyncWriters.billing => 'an owner or receptionist',
    SyncWriters.owner => 'an owner',
  };
}
