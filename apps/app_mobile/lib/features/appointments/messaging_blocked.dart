import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_messaging/ampdent_messaging.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'appointment_messaging.dart';

/// Whether the reminder consent can be asked for on the spot: nobody has
/// answered the question yet. Someone who said no, or withdrew, is not asked
/// again from here; their answer changes on the patient form alone.
bool canAskForReminderConsent(
  SendDecision decision,
  Iterable<DataConsent> consents,
) =>
    decision.reason == 'transactional_consent_missing' &&
    !consents.any((c) => c.purpose == DataPurpose.appointmentReminders);

/// Why [patient] cannot be messaged about an appointment, and the button
/// that puts it right: ask for the consent here, or open the patient form
/// for a missing age, a missing guardian or an earlier no.
class MessagingBlocked extends ConsumerStatefulWidget {
  /// Creates the note.
  const MessagingBlocked({
    super.key,
    required this.patient,
    required this.decision,
    required this.consents,
    this.reasonKey,
    this.beside,
  });

  /// The patient the message is about.
  final Patient patient;

  /// The refusal.
  final SendDecision decision;

  /// The patient's consent ledger.
  final List<DataConsent> consents;

  /// Key of the reason's text.
  final Key? reasonKey;

  /// A button to sit beside this one; without it the button takes the whole
  /// width.
  final Widget? beside;

  @override
  ConsumerState<MessagingBlocked> createState() => _MessagingBlockedState();
}

class _MessagingBlockedState extends ConsumerState<MessagingBlocked> {
  bool _busy = false;

  /// Asks, and records a yes. A "not now" records nothing: it is not a no.
  Future<void> _ask() async {
    final patient = widget.patient;
    final now = ref.read(clockProvider)();
    final minor = patient.ageStatus(now) == AgeStatus.minor;
    final agreed = await ConfirmSheet.show(
      context,
      icon: Icons.chat_outlined,
      title: ReminderConsentStrings.question(patient.displayName, minor: minor),
      message: ReminderConsentStrings.explain,
      confirmLabel: ReminderConsentStrings.yes,
      cancelLabel: ReminderConsentStrings.notNow,
    );
    if (!agreed || !mounted) return;
    setState(() => _busy = true);
    try {
      final ctx = ref.read(actorContextProvider);
      final at = ref.read(clockProvider)().toUtc();
      await ref
          .read(consentRepositoryProvider)
          .recordDataConsent(
            ctx,
            DataConsent(
              id: newId(),
              clinicId: ctx.clinicId,
              patientId: patient.id,
              purpose: DataPurpose.appointmentReminders,
              granted: true,
              noticeVersion: dpdpDataProcessingNotice.version,
              languageCode: patient.preferredLanguage,
              channel: 'inClinic',
              grantedAt: at,
              createdAt: at,
            ),
          );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ask = canAskForReminderConsent(widget.decision, widget.consents);
    final id = widget.patient.id;
    final button = ask
        ? FilledButton.tonalIcon(
            key: ValueKey('reminder-consent-ask-$id'),
            onPressed: _busy ? null : _ask,
            icon: const Icon(Icons.how_to_reg_outlined),
            label: const OneLine(ReminderConsentStrings.ask),
          )
        : OutlinedButton.icon(
            key: ValueKey('reminder-fix-patient-$id'),
            onPressed: () => context.push('/patients/$id/edit'),
            icon: const Icon(Icons.edit_outlined),
            label: const OneLine(ReminderConsentStrings.openPatient),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          sendDenialMessage(widget.decision.reason),
          key: widget.reasonKey,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        if (widget.beside case final beside?)
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [button, beside],
          )
        else
          button,
      ],
    );
  }
}

/// Copy of the reminder consent (English; translation hook via `AppStrings`
/// later).
abstract final class ReminderConsentStrings {
  /// Button that opens the question.
  static const String ask = 'Get consent';

  /// Button that opens the patient form.
  static const String openPatient = 'Edit patient';

  /// The question, put to the guardian for a patient under 18.
  static String question(String name, {required bool minor}) => minor
      ? "Does $name's guardian agree to appointment reminders?"
      : 'Does $name agree to appointment reminders?';

  /// What to tell them before they answer.
  static const String explain =
      'Tell them the clinic will send appointment confirmations and '
      'reminders on WhatsApp, and that they can stop them at any time.';

  /// Records the yes.
  static const String yes = 'Yes, they agreed';

  /// Closes the question and records nothing.
  static const String notNow = 'Not now';
}
