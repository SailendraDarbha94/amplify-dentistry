import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'appointment_form_model.dart';
import 'appointment_messaging.dart';
import 'appointment_providers.dart';
import 'appointment_sender.dart';
import 'appointment_status.dart';
import 'messaging_blocked.dart';
import 'reminders_model.dart';

/// Every patient to remind for tomorrow (or for later today) on one page,
/// one tap each. A tap is the approval: nothing is sent by itself. When a
/// patient writes back, "Confirmed" records it without leaving the list.
class RemindersPage extends ConsumerStatefulWidget {
  /// Creates the page.
  const RemindersPage({super.key});

  @override
  ConsumerState<RemindersPage> createState() => _RemindersPageState();
}

class _RemindersPageState extends ConsumerState<RemindersPage> {
  ReminderDay _day = ReminderDay.tomorrow;

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider)();
    final key = dayKey(_day.dayFrom(now));
    final appointments = ref.watch(dayAppointmentsProvider(key));
    return Scaffold(
      appBar: AppBar(title: const Text('Reminders')),
      body: Column(
        children: [
          Padding(
            padding: AppSpacing.screenPadding,
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<ReminderDay>(
                key: const ValueKey('reminders-day'),
                showSelectedIcon: false,
                segments: [
                  for (final d in ReminderDay.values)
                    ButtonSegment(value: d, label: Text(d.label)),
                ],
                selected: {_day},
                onSelectionChanged: (s) => setState(() => _day = s.single),
              ),
            ),
          ),
          Expanded(
            child: appointments.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ErrorView(
                message: e.toString(),
                onRetry: () => ref.invalidate(dayAppointmentsProvider(key)),
              ),
              data: (all) =>
                  _ReminderList(day: _day, appointments: remindable(all, now)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReminderList extends ConsumerWidget {
  const _ReminderList({required this.day, required this.appointments});

  final ReminderDay day;
  final List<Appointment> appointments;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (appointments.isEmpty) {
      return EmptyState(
        key: const ValueKey('reminders-empty'),
        icon: Icons.event_available_outlined,
        title: day == ReminderDay.tomorrow
            ? 'No one is booked tomorrow'
            : 'No one else is booked today',
      );
    }
    final patients = ref
        .watch(
          patientsByIdsProvider(
            patientIdsKey(appointments.map((a) => a.patientId)),
          ),
        )
        .value;
    final left = notReminded(appointments, day);
    return ListView(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
      children: [
        Padding(
          padding: AppSpacing.horizontalGutter,
          child: Text(
            left == 0
                ? 'Everyone has been reminded'
                : '$left of ${appointments.length} still to remind',
            key: const ValueKey('reminders-left'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final a in appointments)
          _ReminderRow(
            key: ValueKey('reminder-${a.id}'),
            day: day,
            appointment: a,
            patient: patients?[a.patientId],
          ),
      ],
    );
  }
}

class _ReminderRow extends ConsumerStatefulWidget {
  const _ReminderRow({
    super.key,
    required this.day,
    required this.appointment,
    required this.patient,
  });

  final ReminderDay day;
  final Appointment appointment;
  final Patient? patient;

  @override
  ConsumerState<_ReminderRow> createState() => _ReminderRowState();
}

class _ReminderRowState extends ConsumerState<_ReminderRow> {
  bool _busy = false;

  /// Runs [action] once at a time and shows the line it returns, if any.
  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.strings.somethingWentWrong;
    try {
      final text = await action();
      if (text != null) {
        messenger
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(text)));
      }
    } on Object catch (e) {
      const Logger('reminders').warning('reminder action failed', error: e);
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send(Patient patient) => _run(
    () => sendAppointmentMessage(
      ref,
      kind: widget.day.kind,
      appointment: widget.appointment,
      patient: patient,
    ),
  );

  Future<void> _confirm() => _run(() async {
    await ref
        .read(appointmentRepositoryProvider)
        .changeStatus(
          ref.read(actorContextProvider),
          widget.appointment.id,
          AppointmentStatus.confirmed,
          at: ref.read(clockProvider)().toUtc(),
        );
    return null;
  });

  @override
  Widget build(BuildContext context) {
    final a = widget.appointment;
    final patient = widget.patient;
    final theme = Theme.of(context);
    final now = ref.watch(clockProvider)();
    final consents = patient == null
        ? null
        : ref.watch(patientDataConsentsProvider(patient.id)).value;
    final decision = patient == null || consents == null
        ? null
        : AppointmentMessenger.decide(
            patient: patient,
            consents: consents,
            now: now,
          );
    final sentAt = widget.day.sentAt(a);
    final confirmed = a.status == AppointmentStatus.confirmed;
    final blocked = decision != null && !decision.allowed;
    return Card(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.gutter,
        AppSpacing.sm,
        AppSpacing.gutter,
        0,
      ),
      child: InkWell(
        borderRadius: AppRadii.mdAll,
        onTap: () => context.push('/schedule/${a.id}'),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      patient?.displayName ?? context.strings.patient,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    AppFormat.time(a.startsAt),
                    style: theme.textTheme.titleMedium,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                [
                  if (confirmed)
                    appointmentStatusLabel(a.status, context.strings),
                  if (sentAt != null)
                    'Reminder sent ${AppFormat.dateTime(sentAt)}'
                  else if (!confirmed)
                    'Not reminded yet',
                ].join(' · '),
                key: ValueKey('reminder-state-${a.id}'),
                style: theme.textTheme.bodySmall,
              ),
              if (blocked)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: MessagingBlocked(
                    patient: patient!,
                    decision: decision,
                    consents: consents!,
                    reasonKey: ValueKey('reminder-blocked-${a.id}'),
                  ),
                ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  // No send button while the note above says what has to come
                  // first.
                  if (blocked)
                    ...const <Widget>[]
                  else if (sentAt == null)
                    FilledButton.tonalIcon(
                      key: ValueKey('reminder-send-${a.id}'),
                      onPressed: _busy || !(decision?.allowed ?? false)
                          ? null
                          : () => _send(patient!),
                      icon: const Icon(Icons.chat_outlined),
                      label: const Text('Send reminder'),
                    )
                  else
                    OutlinedButton(
                      key: ValueKey('reminder-resend-${a.id}'),
                      onPressed: _busy || !(decision?.allowed ?? false)
                          ? null
                          : () => _send(patient!),
                      child: const Text('Send again'),
                    ),
                  if (!confirmed)
                    OutlinedButton(
                      key: ValueKey('reminder-confirm-${a.id}'),
                      onPressed: _busy ? null : _confirm,
                      child: const Text('Confirmed'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
