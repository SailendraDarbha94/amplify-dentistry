/// State of the link flow (`ClinicLinkController`): where it is, the
/// memberships to choose from and the recorded link.
library;

import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter/foundation.dart';

/// Where the link flow is.
enum LinkPhase {
  /// Nothing running; signed out or not started.
  idle,

  /// Listing memberships and local clinics.
  checking,

  /// The user must pick a clinic or resolve a conflict.
  choosing,

  /// Adopting: the first full pull is running.
  pulling,

  /// Linked; the sync engine may run.
  linked,

  /// Signed in, no clinic anywhere yet: onboarding creates one.
  unlinked,

  /// Something failed; [ClinicLinkState.error] says what.
  failed,
}

/// Why the flow asks the user to choose ([LinkPhase.choosing]).
enum LinkConflict {
  /// No conflict: the account belongs to several clinics, pick one.
  none,

  /// This phone holds a clinic never linked to the server, and the account
  /// belongs to another clinic: keep it and sign out, or replace it.
  localNotLinked,

  /// This phone's clinic is linked, and the signed-in account is not an
  /// active member of it: keep it and sign out (it cannot be replaced from
  /// here), or join with an invite code.
  notAMember,

  /// This phone holds a clinic never linked to the server, and the
  /// signed-in account belongs to no clinic. Creating the clinic on the
  /// server makes this account its owner member
  /// ([ClinicLinkState.ownerName]) for good, so nothing is sent until the
  /// account confirms; or it signs out.
  createOnServer,
}

/// Link flow state for the sign-in and account pages.
@immutable
class ClinicLinkState {
  /// Creates a state.
  const ClinicLinkState({
    this.phase = LinkPhase.idle,
    this.memberships = const [],
    this.hasLocalClinic = false,
    this.conflict = LinkConflict.none,
    this.localClinicName,
    this.ownerName,
    this.link,
    this.error,
    this.pulledRows = 0,
  });

  /// Current phase.
  final LinkPhase phase;

  /// The signed-in user's clinics on the server (for the chooser).
  final List<RemoteMembership> memberships;

  /// Whether the device holds a clinic that is not among [memberships].
  final bool hasLocalClinic;

  /// Why [LinkPhase.choosing] asks.
  final LinkConflict conflict;

  /// Name of the clinic this phone holds, for the conflict copy.
  final String? localClinicName;

  /// Display name of the member the signed-in account becomes when this
  /// phone's clinic is created on the server ([LinkConflict.createOnServer]).
  final String? ownerName;

  /// The recorded link, once [phase] is [LinkPhase.linked].
  final ClinicLink? link;

  /// Error text (error class and table, never row contents).
  final String? error;

  /// Rows applied by the adopt pull, for the progress copy.
  final int pulledRows;

  /// Whether a step is running.
  bool get isBusy => phase == LinkPhase.checking || phase == LinkPhase.pulling;

  /// Whether the device is linked to [clinicId].
  bool isLinkedTo(String clinicId) =>
      phase == LinkPhase.linked && link?.clinicId == clinicId;

  /// Returns a copy with the given fields replaced.
  ClinicLinkState copyWith({
    LinkPhase? phase,
    List<RemoteMembership>? memberships,
    bool? hasLocalClinic,
    LinkConflict? conflict,
    String? localClinicName,
    String? ownerName,
    ClinicLink? link,
    String? error,
    bool clearError = false,
    int? pulledRows,
  }) => ClinicLinkState(
    phase: phase ?? this.phase,
    memberships: memberships ?? this.memberships,
    hasLocalClinic: hasLocalClinic ?? this.hasLocalClinic,
    conflict: conflict ?? this.conflict,
    localClinicName: localClinicName ?? this.localClinicName,
    ownerName: ownerName ?? this.ownerName,
    link: link ?? this.link,
    error: clearError ? null : (error ?? this.error),
    pulledRows: pulledRows ?? this.pulledRows,
  );
}
