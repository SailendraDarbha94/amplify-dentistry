import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/appointments/appointment_status.dart'
    show appointmentStatusTone;
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'today_next_card.dart';
import 'today_providers.dart';
import 'today_queue.dart';
import 'today_strings.dart';

/// Moves an appointment into the chair and opens (or reuses) the visit.
class VisitStarter {
  /// Creates the starter.
  const VisitStarter({
    required this.appointments,
    required this.ctx,
    this.clock = DateTime.now,
  });

  /// Repository used for both writes.
  final AppointmentRepository appointments;

  /// Actor for the writes.
  final ActorContext ctx;

  /// Clock; override in tests.
  final DateTime Function() clock;

  /// Marks [appointment] in-chair (when it is still open) and returns the
  /// patient's open visit, creating one linked to the appointment if none
  /// exists.
  Future<Visit> start(Appointment appointment) async {
    final now = clock().toUtc();
    if (appointment.status.occupiesChair &&
        appointment.status != AppointmentStatus.inChair) {
      await appointments.changeStatus(
        ctx,
        appointment.id,
        AppointmentStatus.inChair,
        at: now,
      );
    }
    final open = await appointments.openVisit(appointment.patientId);
    if (open != null) return open;
    return appointments.startVisit(
      ctx,
      Visit(
        id: newId(),
        clinicId: appointment.clinicId,
        patientId: appointment.patientId,
        providerId: appointment.providerId,
        appointmentId: appointment.id,
        startedAt: now,
        chiefComplaint: appointment.reason.isEmpty ? null : appointment.reason,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }
}

/// Short label for an appointment status.
String appointmentStatusLabel(AppointmentStatus status, AppStrings s) =>
    switch (status) {
      AppointmentStatus.completed => s.completed,
      AppointmentStatus.cancelled => s.cancelled,
      AppointmentStatus.inChair => 'In chair',
      AppointmentStatus.noShow => 'No-show',
      _ => AppFormat.enumLabel(status),
    };

/// Whether the row offers a "Start visit" action.
bool canStartVisit(AppointmentStatus status) =>
    status == AppointmentStatus.scheduled ||
    status == AppointmentStatus.confirmed ||
    status == AppointmentStatus.arrived;

/// The day's patients: who is in the chair, the next one on a card with
/// "Start visit", those after them, and patients nobody marked although
/// their time is long past.
class TodayPatients extends ConsumerWidget {
  /// Creates the section.
  const TodayPatients({super.key, required this.now});

  /// The time it is drawn for.
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appointments = ref.watch(todaysAppointmentsProvider).value;
    if (appointments == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (appointments.isEmpty) {
      return EmptyState(
        key: const ValueKey('today-no-appointments'),
        icon: Icons.event_available_outlined,
        title: 'No appointments today',
        action: FilledButton.tonal(
          onPressed: () => context.push('/schedule/new'),
          child: Text(context.strings.appointment),
        ),
      );
    }
    final patients = ref.watch(todaysPatientsProvider).value ?? const {};
    final queue = DayQueue.of(
      appointments,
      now: now,
      actingMemberId: ref.watch(currentMemberProvider).value?.id,
    );
    final next = queue.next;
    if (queue.nobodyLeft) {
      return Text(
        TodayStrings.noOneLeft,
        key: const ValueKey('today-no-one-left'),
        style: Theme.of(context).textTheme.titleMedium,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (queue.inChair.isNotEmpty) ...[
          AppointmentRows(
            title: TodayStrings.inChair,
            appointments: queue.inChair,
            patients: patients,
            now: now,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (next != null)
          NextPatientCard(
            // A new patient is a new card, not the last one's busy state.
            key: ValueKey('today-next-${next.id}'),
            appointment: next,
            patient: patients[next.patientId],
            place: appointmentPlace(ref, next),
            now: now,
          ),
        for (final (title, list) in [
          (TodayStrings.unmarked, queue.unmarked),
          (TodayStrings.then, queue.then),
        ])
          if (list.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            AppointmentRows(
              title: title,
              appointments: list,
              patients: patients,
              now: now,
            ),
          ],
      ],
    );
  }
}

/// The appointments that need nothing more today, under their own heading
/// (`today-done-heading`); nothing while there are none.
class TodayDone extends ConsumerWidget {
  /// Creates the section.
  const TodayDone({super.key, required this.now});

  /// The time it is drawn for.
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appointments = ref.watch(todaysAppointmentsProvider).value;
    final done = DayQueue.of(appointments ?? const [], now: now).done;
    if (done.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xl),
      child: AppointmentRows(
        title: TodayStrings.doneForToday(done.length),
        titleKey: const ValueKey('today-done-heading'),
        appointments: done,
        patients: ref.watch(todaysPatientsProvider).value ?? const {},
        now: now,
      ),
    );
  }
}

/// Where and with whom [a] is: `Chair 2, Dr. Priya Sharma`. The chair only
/// in a clinic with several, the dentist only when it is not the one acting.
String appointmentPlace(WidgetRef ref, Appointment a) {
  final chairs = ref.watch(chairsProvider).value ?? const <Chair>[];
  final members =
      ref.watch(clinicMembersProvider).value ?? const <ClinicMember>[];
  final acting = ref.watch(currentMemberProvider).value?.id;
  return [
    if (chairs.length > 1)
      // Its number never starts a new line.
      ...chairs
          .where((c) => c.id == a.chairId)
          .map((c) => c.name.replaceAll(' ', '\u00A0')),
    if (acting != null && a.providerId != acting)
      ...members.where((m) => m.id == a.providerId).map((m) => m.displayName),
  ].join(', ');
}

/// A heading and one line per appointment, the first few of a long list and
/// the rest a tap away. A line opens the appointment.
class AppointmentRows extends StatefulWidget {
  /// Creates the list.
  const AppointmentRows({
    super.key,
    required this.title,
    required this.appointments,
    required this.patients,
    required this.now,
    this.titleKey,
  });

  /// How many lines show before the rest is asked for.
  static const int shown = 4;

  /// Heading.
  final String title;

  /// Key of the heading.
  final Key? titleKey;

  /// The appointments, in the order to show them.
  final List<Appointment> appointments;

  /// Their patients by id.
  final Map<String, Patient> patients;

  /// The time they are drawn for.
  final DateTime now;

  @override
  State<AppointmentRows> createState() => _AppointmentRowsState();
}

class _AppointmentRowsState extends State<AppointmentRows> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    // One hidden line would take as much room as its button.
    final cut = !_all && widget.appointments.length > AppointmentRows.shown + 1;
    // Someone in the waiting room is never behind the button.
    final visible = [
      for (final (i, a) in widget.appointments.indexed)
        if (!cut ||
            i < AppointmentRows.shown ||
            a.status == AppointmentStatus.arrived)
          a,
    ];
    final hidden = widget.appointments.length - visible.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.title,
          key: widget.titleKey,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final a in visible)
          _AppointmentRow(
            key: ValueKey('today-appointment-${a.id}'),
            appointment: a,
            patient: widget.patients[a.patientId],
            now: widget.now,
          ),
        if (hidden > 0)
          TextButton(
            onPressed: () => setState(() => _all = true),
            child: Text(TodayStrings.showMore(hidden)),
          ),
      ],
    );
  }
}

class _AppointmentRow extends ConsumerWidget {
  const _AppointmentRow({
    super.key,
    required this.appointment,
    required this.patient,
    required this.now,
  });

  final Appointment appointment;
  final Patient? patient;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.strings;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final a = appointment;
    final place = appointmentPlace(ref, a);
    final about = [
      if (a.reason.isNotEmpty) a.reason,
      if (place.isNotEmpty) place,
    ].join(', ');
    final overdue = isOverdue(a, now);
    final inChair = a.status == AppointmentStatus.inChair;
    return InkWell(
      onTap: () => context.push('/schedule/${a.id}'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSpacing.minTapTarget),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Row(
            children: [
              SizedBox(
                width: 68,
                child: OneLine(
                  AppFormat.time(a.startsAt),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      patient?.displayName ?? s.patient,
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (about.isNotEmpty)
                      Text(
                        about,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (overdue)
                      Text(
                        dueLabel(a, now),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.of(context).warning,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              if (inChair)
                OutlinedButton(
                  key: ValueKey('today-open-${a.id}'),
                  onPressed: () => context.push('/patients/${a.patientId}'),
                  child: const Text(TodayStrings.openFile),
                )
              else ...[
                if (a.status != AppointmentStatus.scheduled)
                  StatusBadge(
                    label: appointmentStatusLabel(a.status, s),
                    tone: appointmentStatusTone(a.status),
                    dense: true,
                  ),
                Icon(Icons.chevron_right, color: muted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
