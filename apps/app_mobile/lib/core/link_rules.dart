/// What to do with a clinic link this phone already holds, given who is
/// signed in and that account's memberships (packages/data/README.md,
/// "Linking a device"). Pure: `ClinicLinkController` acts on the result.
library;

import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter/foundation.dart';

/// The outcome of [decideExistingLink].
@immutable
sealed class LinkStep {
  const LinkStep();
}

/// The link stands: the signed-in account is the one it was made for and,
/// when its memberships were listed, still a member as that member.
class KeepLink extends LinkStep {
  /// Creates the step.
  const KeepLink();
}

/// The link stands and the signed-in account is recorded with it: a link
/// from an older build (no account recorded, or [ClinicLink.unchecked]), or
/// a member row now bound to another account (unlinked and invited again).
class RecordUser extends LinkStep {
  /// Creates the step.
  const RecordUser();
}

/// Another account of the same clinic signed in: the phone switches to
/// [membership]'s member, then the link is re-recorded for it.
class SwitchAccount extends LinkStep {
  /// Creates the step.
  const SwitchAccount(this.membership);

  /// The signed-in account's membership in the linked clinic.
  final RemoteMembership membership;
}

/// The signed-in account is not an active member of the linked clinic:
/// nothing may sync until a member signs in. [others] are its memberships
/// elsewhere, for information only (replacing a linked clinic is refused).
class NotAMember extends LinkStep {
  /// Creates the step.
  const NotAMember(this.others);

  /// The account's memberships in other clinics.
  final List<RemoteMembership> others;
}

/// The memberships could not be listed and the account cannot be trusted
/// without them: the check must be repeated before anything syncs.
class CheckFailed extends LinkStep {
  /// Creates the step.
  const CheckFailed();
}

/// Decides what to do with [link] for the signed-in [userId].
///
/// [memberships] are the account's active memberships, or null when they
/// were not listed (an app start for the account the link was made for)
/// or the listing failed. [appStart] is true only for the check run when
/// the app starts already signed in; a sign-in, a Retry or an invite code
/// is not one.
///
/// Without a listing only the link's own account keeps the link. A link
/// from an older build (no account recorded) is kept at app start, where
/// the account signed in before the upgrade, and never otherwise; once an
/// account signs in on such a link it is marked [ClinicLink.unchecked],
/// which no account matches.
LinkStep decideExistingLink({
  required ClinicLink link,
  required String userId,
  required List<RemoteMembership>? memberships,
  required bool appStart,
}) {
  if (memberships == null) {
    if (link.userId == userId) return const KeepLink();
    if (link.userId == null && appStart) return const KeepLink();
    return const CheckFailed();
  }
  final mine = [
    for (final m in memberships)
      if (m.clinicId == link.clinicId) m,
  ];
  if (mine.isEmpty) return NotAMember(memberships);
  final membership = mine.first;
  if (membership.memberId != link.memberId) return SwitchAccount(membership);
  return link.userId == userId ? const KeepLink() : const RecordUser();
}
