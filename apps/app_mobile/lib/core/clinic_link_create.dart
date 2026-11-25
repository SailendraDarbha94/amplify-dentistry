part of 'clinic_link.dart';

/// Who may create this phone's clinic on the server, or was asked: the
/// account, the clinic, and the owner member the question named (null for
/// the account that set the clinic up in onboarding: its owner, whoever
/// that is).
typedef _CreateRequest = ({String userId, String clinicId, String? ownerId});

/// Pushing a clinic that was never linked (packages/data/README.md,
/// "Linking a device", first device). The server lets the account that
/// creates a clinic take its owner member, and only the owner's account
/// invites or unlinks members (never its own account), so a clinic created
/// under the wrong account cannot be handed back from the app. The run asks
/// first, unless the signed-in account said yes
/// ([ClinicLinkController.confirmCreate]) or set the clinic up itself
/// ([ClinicLinkController.afterOnboarding]).
extension _CreateOnServer on ClinicLinkController {
  /// [ClinicLinkController.run], after the run in flight (if any) has
  /// ended: that run may have decided before the clinic was allowed to be
  /// created.
  Future<void> _runAfterInFlight() async {
    final inFlight = _inFlight;
    if (inFlight != null) await inFlight;
    if (_ref.mounted) await run();
  }

  /// [clinic] is only on this phone and the signed-in account belongs to no
  /// clinic: creates it on the server for an account allowed to, else asks
  /// ([LinkConflict.createOnServer]) and sends nothing.
  Future<void> _createOrAsk(
    SupabaseClient client,
    RemoteClinicLinker linker,
    Clinic clinic,
    AuthUser user,
    int generation,
  ) async {
    final owner = await _localOwner(clinic.id);
    if (!_live(generation, user.id)) return;
    final allowed = _allowed;
    if (allowed != null &&
        allowed.userId == user.id &&
        allowed.clinicId == clinic.id &&
        (allowed.ownerId == null || allowed.ownerId == owner.id)) {
      await _pushLocal(client, linker, clinic.id, owner.id, user, generation);
      return;
    }
    _asked = (userId: user.id, clinicId: clinic.id, ownerId: owner.id);
    _state = _state.copyWith(
      phase: LinkPhase.choosing,
      memberships: const [],
      hasLocalClinic: true,
      conflict: LinkConflict.createOnServer,
      localClinicName: clinic.name,
      ownerName: owner.displayName,
    );
    ClinicLinkController._log.info(
      'asking before this clinic is created on the server',
    );
  }

  /// The member the server binds to the account that pushes [clinicId]: its
  /// owner dentist, else the member this phone acts as.
  Future<ClinicMember> _localOwner(String clinicId) async {
    final members = await _clinics.members(clinicId, includeInactive: true);
    for (final m in members) {
      if (m.role == ClinicRole.ownerDentist) return m;
    }
    final actingId = _ref.read(appSessionProvider).memberId;
    final acting = actingId == null ? null : await _clinics.getMember(actingId);
    if (acting == null || acting.clinicId != clinicId) {
      throw StateError('no owner member on this device');
    }
    return acting;
  }

  /// Pushes [clinicId] with [ownerId] bound to [user], or only records the
  /// link when [user] is already a member of it
  /// ([RemoteClinicLinker.pushLocalClinic]).
  Future<void> _pushLocal(
    SupabaseClient client,
    RemoteClinicLinker linker,
    String clinicId,
    String ownerId,
    AuthUser user,
    int generation,
  ) async {
    final link = await linker.pushLocalClinic(
      localClinicId: clinicId,
      ownerMemberId: ownerId,
      userId: user.id,
    );
    if (!_live(generation, user.id)) return;
    await _finishLinked(client, link, user);
  }
}
