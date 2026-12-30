/// Links this device to a clinic on the server after sign-in, following the
/// `RemoteClinicLinker` rules (packages/data/README.md, "Linking a device"):
///
/// * local clinic, no remote membership -> ask before pushing the local
///   clinic, which makes the signed-in account its owner member (or sign
///   out); not asked right after onboarding while signed in, where the
///   person signed in set the clinic up;
/// * remote membership(s), empty device -> adopt (full pull, skip onboarding);
/// * both present for the same clinic -> just record the link;
/// * both present for different clinics -> ask: keep local (sign out) or
///   replace the local store with the server clinic.
///
/// Afterwards the device is registered in `public.devices`, primary when the
/// data layer's `device.primary` setting names it.
library;

import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthUser;

import 'app_strings.dart';
import 'clinic_link_state.dart';
import 'device_registration.dart';
import 'link_rules.dart';
import 'local_store_wipe.dart';
import 'member_invites.dart';
import 'providers.dart';
import 'session.dart' show listLocalClinics;

export 'clinic_link_state.dart';

part 'clinic_link_account.dart';
part 'clinic_link_create.dart';

/// Builds the linker; tests may swap it.
typedef LinkerFactory = RemoteClinicLinker Function(
  SupabaseClient client,
  AppDatabase db,
);

/// Default linker factory.
final Provider<LinkerFactory> clinicLinkerFactoryProvider =
    Provider<LinkerFactory>(
      (ref) =>
          (client, db) => RemoteClinicLinker(client: client, db: db),
    );

/// Runs the link rules and keeps the result for the UI and the sync engine.
class ClinicLinkController extends Notifier<ClinicLinkState> {
  static const Logger _log = Logger('clinic-link');

  /// How long a link check waits for the signed-in account's memberships.
  static const Duration membershipTimeout = Duration(seconds: 10);

  /// Bumped by every run and by sign-out: a step of an older run, or of a
  /// run whose account has signed out, commits nothing.
  int _generation = 0;

  /// The run in flight and the account it runs for: a second [run] for the
  /// same account joins it instead of linking twice.
  Future<void>? _inFlight;
  String? _inFlightUser;

  /// The create-on-server question open for an account, and the account
  /// that may create this phone's clinic on the server without being asked
  /// ([confirmCreate], [afterOnboarding]). In memory only, and dropped when
  /// the account signs out or changes: an app start or the next sign-in
  /// asks again.
  _CreateRequest? _asked;
  _CreateRequest? _allowed;

  /// A link step may finish after the container is gone (a test ending, a
  /// sign-out mid-pull); writes after disposal are dropped.
  @override
  set state(ClinicLinkState value) {
    if (ref.mounted) super.state = value;
  }

  @override
  ClinicLinkState build() {
    ref.listen(cloudAuthProvider, (previous, next) {
      final was = previous?.isSignedIn ?? false;
      final otherUser = was && previous?.user?.id != next.user?.id;
      if (!next.isSignedIn || otherUser) {
        // Asked of, or answered by, an account that is gone.
        _asked = null;
        _allowed = null;
      }
      if (next.isSignedIn && (!was || otherUser)) unawaited(run());
      if (!next.isSignedIn && was) {
        _generation++;
        _inFlight = null;
        _inFlightUser = null;
        state = const ClinicLinkState();
        ref.read(createClinicChoiceProvider.notifier).reset();
        ref.read(inviteClaimProvider.notifier).clear();
      }
    });
    return const ClinicLinkState();
  }

  SupabaseClient? get _client => ref.read(cloudClientProvider);
  AppDatabase get _db => ref.read(databaseProvider);
  AuthUser? get _user => ref.read(cloudAuthProvider).user;
  ClinicRepository get _clinics => ref.read(clinicRepositoryProvider);

  RemoteClinicLinker _linker(SupabaseClient client) =>
      ref.read(clinicLinkerFactoryProvider)(client, _db);

  // For the account check in clinic_link_account.dart: an extension may
  // not touch the protected `ref` and `state` itself.
  Ref get _ref => ref;
  ClinicLinkState get _state => state;
  set _state(ClinicLinkState value) => state = value;

  /// Whether a step of run [generation] for [userId] may still commit.
  bool _live(int generation, String userId) =>
      ref.mounted && generation == _generation && _user?.id == userId;

  /// Runs [run] once when the app starts already signed in: the only run
  /// that may keep a link without listing the account's memberships.
  Future<void> ensureStarted() async {
    if (state.phase == LinkPhase.idle && _user != null) {
      await run(appStart: true);
    }
  }

  /// Applies the rules from the current local and remote state. Every run
  /// but the app start's ([appStart], from [ensureStarted]) lists the
  /// account's memberships before trusting an existing link. A call while
  /// a run for the same account is in flight joins that run, unless an
  /// invite code arrived meanwhile: that code gets a run of its own.
  Future<void> run({bool appStart = false}) {
    final user = _user;
    final inFlight = _inFlight;
    if (inFlight != null && user != null && _inFlightUser == user.id) {
      return inFlight.then((_) {
        if (ref.mounted && ref.read(inviteClaimProvider).hasPendingCode) {
          return run();
        }
      });
    }
    final generation = ++_generation;
    final future = _run(generation, appStart: appStart);
    _inFlight = future;
    _inFlightUser = user?.id;
    return future.whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
        _inFlightUser = null;
      }
    });
  }

  Future<void> _run(int generation, {required bool appStart}) async {
    final client = _client;
    final user = _user;
    if (client == null || user == null) {
      state = const ClinicLinkState();
      return;
    }
    state = state.copyWith(phase: LinkPhase.checking, clearError: true);
    try {
      // An invite code typed on the sign-in page is redeemed first; the
      // membership it creates is then adopted by the rules below. A refusal
      // is kept in the invite state (the code field shows it) and the rules
      // run as if no code had been typed.
      final invites = ref.read(inviteClaimProvider.notifier);
      if (ref.read(inviteClaimProvider).hasPendingCode) {
        if (await invites.claimPending(client)) {
          _log.info('invite claimed; adopting the clinic');
        }
      }
      if (!_live(generation, user.id)) return;
      final linker = _linker(client);
      final session = ref.read(appSessionProvider);
      final existing = await linker.currentLink();
      final local = await listLocalClinics(_db);
      if (existing != null && local.any((c) => c.id == existing.clinicId)) {
        if (session.hasClinic && existing.clinicId == session.clinicId) {
          await _checkExisting(
            client,
            linker,
            existing,
            user,
            generation,
            appStart: appStart,
          );
          return;
        }
        if (!session.hasClinic &&
            existing.mode == ClinicLinkMode.adoptedRemote) {
          // An adopt whose first pull did not finish: complete it for an
          // account of the clinic, rather than linking the partial clinic
          // as this phone's own.
          await _resumeAdopt(client, linker, existing, user, generation);
          return;
        }
      }
      final memberships = await linker.listMemberships(user.id);
      if (!_live(generation, user.id)) return;
      if (local.isNotEmpty) {
        final clinic = local.first;
        if (memberships.isEmpty) {
          await _createOrAsk(client, linker, clinic, user, generation);
          return;
        }
        if (memberships.any((m) => m.clinicId == clinic.id)) {
          // Already a member of this phone's clinic: the push only records
          // the link.
          final owner = await _localOwner(clinic.id);
          await _pushLocal(
            client,
            linker,
            clinic.id,
            owner.id,
            user,
            generation,
          );
          return;
        }
        state = state.copyWith(
          phase: LinkPhase.choosing,
          memberships: memberships,
          hasLocalClinic: true,
          conflict: LinkConflict.localNotLinked,
          localClinicName: clinic.name,
        );
        return;
      }
      if (memberships.isEmpty) {
        state = state.copyWith(
          phase: LinkPhase.unlinked,
          memberships: const [],
          hasLocalClinic: false,
          conflict: LinkConflict.none,
        );
        return;
      }
      if (memberships.length == 1) {
        await _adopt(memberships.single, generation);
        return;
      }
      state = state.copyWith(
        phase: LinkPhase.choosing,
        memberships: memberships,
        hasLocalClinic: false,
        conflict: LinkConflict.none,
      );
    } on Object catch (e, st) {
      if (_live(generation, user.id)) _fail('link check', e, st);
    }
  }

  /// Second device: records [membership], pulls everything and activates the
  /// session with the remote clinic and member. The device must be empty.
  Future<void> adopt(RemoteMembership membership) =>
      _adopt(membership, _generation);

  Future<void> _adopt(RemoteMembership membership, int generation) async {
    final client = _client;
    final user = _user;
    if (client == null || user == null) return;
    state = state.copyWith(
      phase: LinkPhase.pulling,
      clearError: true,
      pulledRows: 0,
    );
    try {
      final link = await _linker(client)
          .adoptRemoteClinic(membership, userId: user.id);
      await _completeAdopt(client, link, user, generation);
    } on Object catch (e, st) {
      if (_live(generation, user.id)) _fail('adopt', e, st);
    }
  }

  /// Conflict resolution: discard this device's never-linked local store
  /// and adopt [membership]. The caller must have confirmed with the user.
  /// Refused when this phone's clinic is linked to the server: its data
  /// includes changes not yet sent and may include photo, signature and scan
  /// files not copied yet, whatever the screen offered.
  Future<void> replaceLocalWith(RemoteMembership membership) async {
    final client = _client;
    if (client == null) return;
    final link = await _linker(client).currentLink();
    final local = await listLocalClinics(_db);
    if (link != null && local.any((c) => c.id == link.clinicId)) {
      _fail(
        'replace',
        StateError(MobileStrings.linkedClinicNotReplaced),
        StackTrace.current,
      );
      return;
    }
    state = state.copyWith(phase: LinkPhase.pulling, clearError: true);
    try {
      await wipeLocalStore(
        _db,
        storeDirectory: ref.read(appStoreDirectoryProvider),
        keepClinicId: membership.clinicId,
      );
      ref.read(appSessionProvider.notifier).reset();
      _log.warning('local store wiped to adopt a server clinic');
    } on Object catch (e, st) {
      _fail('wipe', e, st);
      return;
    }
    await adopt(membership);
  }

  /// Conflict resolution: keep the local clinic and sign out.
  Future<void> keepLocalAndSignOut() async {
    await ref.read(signOutProvider)();
    state = const ClinicLinkState();
  }

  /// The yes to [LinkConflict.createOnServer]: this phone's clinic is
  /// created on the server with the signed-in account as the owner member
  /// the question named. Does nothing unless that question is open for the
  /// signed-in account.
  Future<void> confirmCreate() async {
    final asked = _asked;
    if (asked == null ||
        asked.userId != _user?.id ||
        state.phase != LinkPhase.choosing ||
        state.conflict != LinkConflict.createOnServer) {
      return;
    }
    _allowed = asked;
    await _runAfterInFlight();
  }

  /// Called when onboarding has created a clinic while signed in. The
  /// account signed in set the clinic up and named its owner, so the clinic
  /// is created on the server without asking.
  Future<void> afterOnboarding() async {
    final user = _user;
    if (user == null) return;
    final clinicId = ref.read(appSessionProvider).clinicId;
    if (clinicId != null) {
      _allowed = (userId: user.id, clinicId: clinicId, ownerId: null);
    }
    await _runAfterInFlight();
  }

  /// The sync engine stopped because the server refused this account's
  /// writes and no longer lists it as an active member of the linked
  /// clinic (`SyncState.accessLost`: an owner unlinked or deactivated it
  /// while it stayed signed in). Lists the memberships again, as a sign-in
  /// does: the not-a-member card shows and the sync stays off, or another
  /// membership of the account in the clinic is switched to.
  Future<void> recheckMembership() async {
    if (_user == null || state.phase != LinkPhase.linked) return;
    _log.warning('the server refused this account; checking the link again');
    await run();
  }

  Future<void> _finishLinked(
    SupabaseClient client,
    ClinicLink link,
    AuthUser user,
  ) async {
    final syncState = DriftSyncStateRepository(_db);
    final session = ref.read(appSessionProvider);
    if (await syncState.read(SyncStateKeys.deviceId) == null) {
      await syncState.write(SyncStateKeys.deviceId, session.deviceId);
    }
    unawaited(ref.read(continueOfflineProvider.notifier).clear());
    ref.read(createClinicChoiceProvider.notifier).reset();
    _asked = null;
    _allowed = null;
    state = state.copyWith(
      phase: LinkPhase.linked,
      link: link,
      memberships: const [],
      hasLocalClinic: false,
      conflict: LinkConflict.none,
      clearError: true,
    );
    _log.info('linked (${link.mode.name})');
    // The devices list was read again when the link appeared, before this
    // phone was in it.
    if (await registerDevice(client, link.clinicId) && ref.mounted) {
      ref.read(deviceRegistrationsProvider.notifier).recorded();
    }
  }

  /// Registers this device in `public.devices` under the signed-in account
  /// ([registerLinkedDevice]); whether the server took it.
  Future<bool> registerDevice(SupabaseClient client, String clinicId) =>
      registerLinkedDevice(
        client: client,
        clinics: _clinics,
        clinicId: clinicId,
        deviceId: ref.read(appSessionProvider).deviceId,
      );

  void _fail(String step, Object e, StackTrace st) {
    final text = e is SyncFailure
        ? e.message
        : e is StateError
        ? e.message
        : e is PostgrestException
        ? 'PostgrestException ${e.code ?? ''}'.trim()
        : '${e.runtimeType}';
    _log.error('$step failed: $text', stackTrace: st);
    state = state.copyWith(phase: LinkPhase.failed, error: text);
  }
}

/// Link flow state and actions.
final NotifierProvider<ClinicLinkController, ClinicLinkState>
clinicLinkProvider = NotifierProvider<ClinicLinkController, ClinicLinkState>(
  ClinicLinkController.new,
);
