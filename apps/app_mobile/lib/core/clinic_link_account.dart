part of 'clinic_link.dart';

/// The check of a clinic link this phone already holds against the
/// signed-in account (link_rules.dart), and the account switch it can lead
/// to (packages/data/README.md, "Linking a device").
extension _AccountCheck on ClinicLinkController {
  /// The link names this phone's clinic: keep it, record the account with
  /// it, switch to the signed-in account's member, or stop (not a member,
  /// or the check could not run). A sign-in on a link from an older build
  /// marks it unchecked first, so a failed check stays failed across
  /// restarts.
  Future<void> _checkExisting(
    SupabaseClient client,
    RemoteClinicLinker linker,
    ClinicLink existing,
    AuthUser user,
    int generation, {
    required bool appStart,
  }) async {
    var link = existing;
    if (!appStart && link.userId == null) {
      link = await linker.markUnchecked(link);
    }
    final listNow = !appStart || link.userId != user.id;
    final memberships = listNow
        ? await _listMemberships(linker, user.id)
        : null;
    if (!_live(generation, user.id)) return;
    final step = decideExistingLink(
      link: link,
      userId: user.id,
      memberships: memberships,
      appStart: appStart,
    );
    switch (step) {
      case KeepLink():
        await _finishLinked(client, link, user);
        // Kept without a listing (app start, or the listing failed): the
        // membership is checked in the background.
        if (memberships == null) {
          unawaited(_recheckLater(client, linker, link, user, generation));
        }
      case RecordUser():
        if (link.userId?.isNotEmpty ?? false) {
          await _recordAccountChange(link, user, link.memberId);
        }
        await _requeueRefused(client, link.clinicId);
        await _finishLinked(
          client,
          await linker.recordUser(link, user.id),
          user,
        );
      case SwitchAccount(:final membership):
        await _switchAccount(
          client,
          linker,
          link,
          membership,
          user,
          generation,
        );
      case NotAMember(:final others):
        await _showNotAMember(others);
      case CheckFailed():
        throw const SyncFailure(
          SyncFailureKind.transient,
          MobileStrings.linkCheckFailed,
        );
    }
  }

  /// An adopt whose first pull failed part way: completed for the account
  /// the link was made for, or for another account of the clinic (relinked
  /// to its member first); any other account gets the not-a-member state.
  Future<void> _resumeAdopt(
    SupabaseClient client,
    RemoteClinicLinker linker,
    ClinicLink existing,
    AuthUser user,
    int generation,
  ) async {
    if (existing.userId == user.id) {
      await _completeAdopt(client, existing, user, generation);
      return;
    }
    final memberships = await _listMemberships(linker, user.id);
    if (!_live(generation, user.id)) return;
    if (memberships == null) {
      throw const SyncFailure(
        SyncFailureKind.transient,
        MobileStrings.linkCheckFailed,
      );
    }
    final mine = [
      for (final m in memberships)
        if (m.clinicId == existing.clinicId) m,
    ];
    if (mine.isEmpty) {
      await _showNotAMember(memberships);
      return;
    }
    final link = await linker.relink(existing, mine.first, user.id);
    await _completeAdopt(client, link, user, generation);
  }

  /// The memberships of [userId], or null when they cannot be listed in
  /// time ([ClinicLinkController.membershipTimeout]).
  Future<List<RemoteMembership>?> _listMemberships(
    RemoteClinicLinker linker,
    String userId,
  ) async {
    try {
      return await linker
          .listMemberships(userId)
          .timeout(ClinicLinkController.membershipTimeout);
    } on Object catch (e) {
      ClinicLinkController._log.warning(
        'memberships not listed (${e.runtimeType})',
      );
      return null;
    }
  }

  /// A link kept without a listing (at app start the link's own account is
  /// linked at once, offline too) is checked afterwards: a membership that
  /// is gone (unlinked or deactivated on the server) stops the sync, and an
  /// account that turns out to be another member is switched to.
  Future<void> _recheckLater(
    SupabaseClient client,
    RemoteClinicLinker linker,
    ClinicLink existing,
    AuthUser user,
    int generation,
  ) async {
    final memberships = await _listMemberships(linker, user.id);
    if (memberships == null ||
        !_live(generation, user.id) ||
        _state.phase != LinkPhase.linked) {
      return;
    }
    final step = decideExistingLink(
      link: existing,
      userId: user.id,
      memberships: memberships,
      appStart: false,
    );
    try {
      switch (step) {
        case NotAMember(:final others):
          await _showNotAMember(others);
        case SwitchAccount(:final membership):
          await _switchAccount(
            client,
            linker,
            existing,
            membership,
            user,
            generation,
          );
        case KeepLink() || RecordUser() || CheckFailed():
          break;
      }
    } on Object catch (e, st) {
      if (_live(generation, user.id)) _fail('account check', e, st);
    }
  }

  /// Another account of the same clinic signed in. Its member row is made
  /// local first (a pull), the phone switches to that member (a `login`
  /// audit event), and only then is the link re-recorded: until that last
  /// write the stored account still differs, so an interrupted switch is
  /// checked again on the next run.
  Future<void> _switchAccount(
    SupabaseClient client,
    RemoteClinicLinker linker,
    ClinicLink existing,
    RemoteMembership membership,
    AuthUser user,
    int generation,
  ) async {
    if (await _clinics.getMember(membership.memberId) == null) {
      _state = _state.copyWith(phase: LinkPhase.pulling, pulledRows: 0);
      await _pullOnce(client, existing.clinicId);
      if (await _clinics.getMember(membership.memberId) == null) {
        throw StateError("this account's member record did not arrive");
      }
    }
    if (!_live(generation, user.id)) return;
    if (_ref.read(appSessionProvider).memberId != membership.memberId) {
      await _ref
          .read(appSessionProvider.notifier)
          .switchMember(memberId: membership.memberId);
    }
    await _recordAccountChange(existing, user, membership.memberId);
    // Before the relink, which stays the last write: an interrupted switch
    // repeats all of it on the next run.
    await _requeueRefused(client, existing.clinicId);
    final link = await linker.relink(existing, membership, user.id);
    ClinicLinkController._log.info(
      'another account signed in; acting as its member',
    );
    await _finishLinked(client, link, user);
  }

  /// A `login` audit event for the account change itself, kept even when
  /// the acting member stays the same.
  Future<void> _recordAccountChange(
    ClinicLink before,
    AuthUser user,
    String memberId,
  ) => _ref
      .read(auditRepositoryProvider)
      .append(
        ActorContext(
          clinicId: before.clinicId,
          actorId: memberId,
          deviceId: _ref.read(appSessionProvider).deviceId,
        ),
        action: AuditAction.login,
        entityType: 'ClinicLink',
        entityId: before.clinicId,
        before: {'userId': before.userId, 'memberId': before.memberId},
        after: {'userId': user.id, 'memberId': memberId},
        reason: 'Another account signed in on this phone',
      );

  /// Entries the server refused with 403 (an older build could push them
  /// with another account's token) get another try under this account,
  /// whenever the account recorded with the link changes.
  Future<void> _requeueRefused(SupabaseClient client, String clinicId) async {
    final outbox = DriftOutboxRepository(_db);
    final repair = SyncRepairService(
      db: _db,
      client: client,
      clinicId: clinicId,
      outbox: outbox,
      syncState: DriftSyncStateRepository(_db),
      audit: _ref.read(auditRepositoryProvider),
    );
    for (final e in await outbox.held(clinicId)) {
      if (e.status == OutboxStatus.quarantined && e.serverStatusCode == 403) {
        await repair.retry(e.id);
      }
    }
  }

  /// The signed-in account is not a member of this phone's linked clinic:
  /// the sync stays off and the conflict card offers signing out or an
  /// invite code, never replacing the clinic.
  Future<void> _showNotAMember(List<RemoteMembership> others) async {
    final local = await listLocalClinics(_db);
    _state = _state.copyWith(
      phase: LinkPhase.choosing,
      memberships: others,
      hasLocalClinic: true,
      conflict: LinkConflict.notAMember,
      localClinicName: local.isEmpty ? null : local.first.name,
    );
    ClinicLinkController._log.warning(
      "the signed-in account is not a member of this phone's clinic",
    );
  }

  /// The first full pull of an adopted [link], then the session and the
  /// link state. Also resumes an adopt whose pull was interrupted.
  Future<void> _completeAdopt(
    SupabaseClient client,
    ClinicLink link,
    AuthUser user,
    int generation,
  ) async {
    _state = _state.copyWith(
      phase: LinkPhase.pulling,
      clearError: true,
      pulledRows: 0,
    );
    await _pullOnce(client, link.clinicId);
    if (await _clinics.getClinic(link.clinicId) == null) {
      throw StateError('clinic row did not arrive in the first pull');
    }
    if (!_live(generation, user.id)) return;
    await _ref
        .read(appSessionProvider.notifier)
        .activate(clinicId: link.clinicId, memberId: link.memberId);
    await _finishLinked(client, link, user);
  }

  /// One pull of [clinicId] through a one-off engine (pull only, so it
  /// needs no account check).
  Future<void> _pullOnce(SupabaseClient client, String clinicId) async {
    final engine = SupabaseSyncEngine(
      client: client,
      db: _db,
      clinicId: clinicId,
      accessTokenProvider: _ref.read(accessTokenProvider),
    );
    try {
      await engine.pullSince(null);
      if (engine.current.status != SyncStatus.idle) {
        throw SyncFailure(
          SyncFailureKind.transient,
          engine.current.error ?? 'pull did not complete',
        );
      }
      _state = _state.copyWith(pulledRows: engine.lastPullReport?.applied ?? 0);
    } finally {
      // Not awaited: the one-off engine is never reused, and its stream
      // teardown (drift cancels through a zero timer) must not hold up
      // what follows.
      unawaited(engine.dispose());
    }
  }
}
