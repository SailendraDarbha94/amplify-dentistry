/// User-facing strings. Re-exports the design-system [AppStrings] table so
/// features import one place; Hindi and Telugu tables plug in through
/// [AppStringsScope] later without touching call sites.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/widgets.dart';

export 'package:ampdent_ui/ampdent_ui.dart'
    show AppStrings, AppStringsScope, appStringsEn;

/// Convenience accessor: `context.strings.save`.
extension AppStringsContext on BuildContext {
  /// The nearest [AppStrings] table (English when no scope is installed).
  AppStrings get strings => AppStrings.of(this);
}

/// Strings specific to the mobile app that are not in the shared table yet.
/// Kept as a single English map so a translation hook can replace it.
abstract final class MobileStrings {
  /// Shown on every feature page that a later build fills in.
  static const String comingInThisBuild = 'Coming in this build';

  /// Onboarding title.
  static const String setUpYourClinic = 'Set up your clinic';

  /// On the clinic settings the server takes from the owner alone, for
  /// everyone else.
  static const String clinicOwnerOnly =
      "Only the clinic's owner can change this.";

  /// Under the clinic's UPI id field, at setup and in settings: what the
  /// id is used for.
  static const String upiIdHint =
      'Optional; patients scan a QR to pay, at payment and on invoices';

  /// Validation message for the mandatory council registration number.
  static const String registrationNumberRequired =
      'Registration number is required (DCI Code 3.4.1)';

  /// Validation message for a mandatory guardian on a minor.
  static const String guardianRequiredForMinor =
      'Guardian name and phone are required for patients under 18';

  /// Sign-in page title on a fresh install.
  static const String signInOrContinueOffline = 'Sign in or continue offline';

  /// Link that skips sign-in on a fresh install.
  static const String continueOffline = 'Continue offline';

  /// Shown wherever a cloud feature needs a project that is not set up.
  static const String cloudNotConfigured = 'Cloud not configured';

  /// How to set the cloud up (shown under [cloudNotConfigured]).
  static const String cloudNotConfiguredHelp =
      'Run the app with --dart-define-from-file=env.json carrying '
      'SUPABASE_URL and SUPABASE_ANON_KEY. Until then everything stays on '
      'this phone and WhatsApp messages open from it. See docs/SETUP-CLOUD.md.';

  /// Snackbar when a message was queued for the Cloud API.
  static const String queuedForDelivery =
      'Queued; WhatsApp delivery is handled by the server';

  /// Path of the founder's setup guide in the repository.
  static const String setupGuidePath = 'docs/SETUP-CLOUD.md';

  /// Conflict card title: the signed-in account is not a member of the
  /// clinic this phone is linked to.
  static String notAMemberTitle(String? clinic) => clinic == null
      ? "This account is not a member of this phone's clinic"
      : 'This account is not a member of $clinic';

  /// Conflict card body under [notAMemberTitle].
  static const String notAMemberBody =
      "This phone's clinic stays as it is and does not sync until one of its "
      'members signs in. Sign out and sign in with an account of this '
      "clinic, or enter an invite code from the clinic's owner.";

  /// Heading over the account's other clinics in the not-a-member card.
  static const String accountBelongsTo = 'This account belongs to:';

  /// Who is signed in, above the link choices.
  static String signedInAs(String account) => 'Signed in as $account';

  /// The account's place in a clinic: its role and member name.
  static String memberAs(String role, String name) =>
      name.isEmpty ? role : '$role, as $name';

  /// The link check could not list the signed-in account's memberships.
  static const String linkCheckFailed =
      "Could not check this account against this phone's clinic. Retry "
      'when the phone is online.';

  /// Replacing a linked clinic is refused.
  static const String linkedClinicNotReplaced =
      "This phone's clinic is linked to the server, so it is never replaced "
      'here. Sign in with an account of that clinic.';

  /// Account page badge and action for the not-a-member state.
  static const String notAMemberBadge = 'Not a member';
  static const String notAMemberAction = 'Sign out or use an invite code';

  /// Shown while sign-out first sends what is waiting.
  static const String sendingBeforeSignOut =
      'Sending waiting changes before signing out...';

  /// Button that keeps this phone's clinic and signs out.
  static const String keepClinicAndSignOut =
      "Keep this phone's clinic and sign out";

  /// Subtitle of the card that asks before this phone's clinic is created
  /// on the server.
  static const String onlyOnThisPhone = 'Only on this phone so far';

  /// Asked before this phone's never-linked clinic is created on the
  /// server, which makes the signed-in account its owner member.
  static String createOnServerQuestion(
    String? clinic,
    String? account,
    String? owner,
  ) =>
      'Create ${clinic ?? "this phone's clinic"} on the server with '
      '${account ?? 'this account'} as ${owner ?? 'its owner'}?';

  /// What the answer to [createOnServerQuestion] decides.
  static String createOnServerBody(String? owner) {
    final who = owner ?? "the clinic's owner";
    return "This account becomes the clinic's owner, and the app cannot hand "
        'the clinic to another account later; only the owner invites or '
        'unlinks members. Not $who? Sign out, let $who sign in here first, '
        'then ask for an invite code. Nothing on this phone is lost either '
        'way.';
  }

  /// Yes to [createOnServerQuestion].
  static String createOnServerConfirm(String? owner) =>
      owner == null ? 'Create it on the server' : 'Create it as $owner';

  /// No to [createOnServerQuestion].
  static const String signOutInstead = 'Sign out instead';

  /// Account page action while [createOnServerQuestion] waits for an answer.
  static const String createOnServerAction = 'Create on the server or sign out';

  /// Sign-out confirmation on the account page.
  static const String signOutMessage =
      'Patient records stay on this phone and keep working offline. Changes '
      'still waiting are sent first while the phone is online; anything '
      'left is sent when an account of this clinic next signs in here.';

  /// Settings > GST note for a clinic without a GSTIN.
  static const String gstNotRegisteredNote =
      'Receipts and estimates carry no GST. Add a GSTIN in Clinic profile '
      'once registered; the rates below apply from then.';

  /// Under the date in the GST Add rate dialog when the class already has a
  /// rate from that date: saving replaces it.
  static String gstRateReplaces(String rate, String date) =>
      'Replaces $rate from $date';

  /// Banner and account-page copy for rejected sync rows.
  static String changesNeedAttention(int count) =>
      count == 1 ? '1 change needs attention' : '$count changes need attention';

  /// Snackbar when a photo could not be stored.
  static const String photoNotSaved =
      'Could not save this photo. Try again, or take it with the camera.';

  /// Shown under the attach button when a licence scan could not be stored.
  static const String documentNotAttached =
      'Could not attach this image. Take a photo of the document instead.';

  /// Banner, account-page and repair copy: the server refused this
  /// account's writes and does not list it as a member of this phone's
  /// clinic (unlinked or deactivated while signed in).
  static const String accountCannotSync =
      'This account can no longer sync this clinic';

  /// Who must sign in for the changes the server refused for this
  /// account's role: "3 billing changes are waiting for an owner or
  /// receptionist account".
  static String changesWaitingForRole(RoleHold hold) {
    final what = switch (hold.writers) {
      SyncWriters.billing => 'billing',
      SyncWriters.owner => 'clinic setup',
      SyncWriters.members => 'other',
    };
    final changes = hold.rows == 1
        ? '1 $what change is'
        : '${hold.rows} $what changes are';
    return '$changes waiting for ${_accountWith(hold.writers.roles)}';
  }

  /// "an owner or receptionist account" for [roles], in their order.
  static String _accountWith(Set<ClinicRole>? roles) {
    if (roles == null || roles.isEmpty) return 'another account';
    final words = roles.map(_roleWord).join(' or ');
    final article = 'aeiou'.contains(words[0]) ? 'an' : 'a';
    return '$article $words account';
  }

  static String _roleWord(ClinicRole role) => switch (role) {
    ClinicRole.ownerDentist => 'owner',
    ClinicRole.associateDentist => 'associate dentist',
    ClinicRole.visitingSpecialist => 'visiting specialist',
    ClinicRole.receptionist => 'receptionist',
    ClinicRole.assistant => 'assistant',
    ClinicRole.accountant => 'accountant',
    ClinicRole.lab => 'lab',
  };

  /// Under the drug search: opens the form for a medicine the list lacks.
  static const String rxNotInList = 'Not in the list? Type it in';

  /// Title of the form for a medicine typed by hand.
  static const String rxTypeMedicine = 'Medicine not in the list';

  /// What the app does not know about a medicine typed by hand.
  static const String rxTypedMedicineNote =
      'Recorded allergies are checked against the name you type. The '
      "list's pregnancy and child cautions do not cover this medicine.";

  /// Field labels of a prescription line that can be typed by hand.
  static const String rxGenericName = 'Generic name';
  static const String rxStrength = 'Strength';
  static const String rxForm = 'Form';

  /// Under the generic name: how it prints.
  static const String rxGenericNameHelper = 'Printed in capitals';

  /// Example inside the empty strength field.
  static const String rxStrengthHint = '250 mg, 0.2%';

  /// Tag on a line whose medicine is in no list.
  static const String rxTypedByHand = 'Typed by hand';

  /// Empty prescription: where its lines come from.
  static const String rxNoDrugsYet =
      'Add from the list or type a medicine in; quantities are computed '
      'from dose, frequency and days.';

  /// Above a disabled Done on a line: the fields still empty.
  static String rxStillToFill(List<String> fields) =>
      'Still to fill in: ${fields.join(', ')}';

  /// Data-ownership statement shown on the About page.
  static const String dataOwnership =
      'Your clinic owns its data. A full export of every patient record, '
      'invoice, consent and audit event is available at any time from '
      'More > Export, with no fee and no waiting period.';
}
