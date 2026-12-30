import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/appointments/appointment_status.dart'
    show appointmentStatusTone;
import 'package:ampdent_mobile/features/patients/patient_header.dart'
    show redFlagLabel;
import 'package:ampdent_mobile/features/patients/patient_providers.dart';
import 'package:ampdent_mobile/features/recall/patient_messenger.dart'
    show linkLauncherProvider;
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'today_appointments.dart';
import 'today_queue.dart';
import 'today_strings.dart';

/// Whether [role] sees a patient's medical warnings on the open Today page:
/// everyone who meets the patient, not the accountant or the lab.
bool seesMedicalWarnings(ClinicRole? role) => switch (role) {
  null || ClinicRole.accountant || ClinicRole.lab => false,
  _ => true,
};

/// The patient to see next, with what the dentist wants to know before they
/// sit down and the button that starts the visit. A tap anywhere else opens
/// the appointment, where it can be moved, cancelled or marked as a no-show.
class NextPatientCard extends ConsumerStatefulWidget {
  /// Creates the card.
  const NextPatientCard({
    super.key,
    required this.appointment,
    required this.patient,
    required this.place,
    required this.now,
  });

  /// The appointment.
  final Appointment appointment;

  /// Its patient; null while loading.
  final Patient? patient;

  /// Chair and dentist, when the clinic has more than one; else empty.
  final String place;

  /// The time the card is drawn for.
  final DateTime now;

  @override
  ConsumerState<NextPatientCard> createState() => _NextPatientCardState();
}

class _NextPatientCardState extends ConsumerState<NextPatientCard> {
  bool _busy = false;

  /// Runs [action] once at a time and says so when it fails.
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.strings.somethingWentWrong;
    try {
      await action();
    } on Object catch (e) {
      const Logger('today').warning('next patient action failed', error: e);
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() => _run(() async {
    final router = GoRouter.of(context);
    await VisitStarter(
      appointments: ref.read(appointmentRepositoryProvider),
      ctx: ref.read(actorContextProvider),
      clock: ref.read(clockProvider),
    ).start(widget.appointment);
    unawaited(router.push('/patients/${widget.appointment.patientId}'));
  });

  Future<void> _arrived() => _run(
    () => ref
        .read(appointmentRepositoryProvider)
        .changeStatus(
          ref.read(actorContextProvider),
          widget.appointment.id,
          AppointmentStatus.arrived,
          at: ref.read(clockProvider)().toUtc(),
        ),
  );

  Future<void> _call(String phone) => _run(() async {
    final messenger = ScaffoldMessenger.of(context);
    final opened = await ref.read(linkLauncherProvider)(
      Uri(scheme: 'tel', path: phone),
    );
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text(TodayStrings.couldNotCall)),
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final a = widget.appointment;
    final patient = widget.patient;
    final arrived = a.status == AppointmentStatus.arrived;
    final phone = patient?.messagingPhone(widget.now) ?? '';
    final overdue = isOverdue(a, widget.now);
    final about = [
      if (patient != null && patient.ageYears(widget.now) != null)
        AppFormat.age(patient, widget.now),
      if (a.reason.isNotEmpty) a.reason,
      if (widget.place.isNotEmpty) widget.place,
    ].join('  ·  ');
    return Card(
      key: const ValueKey('today-next-card'),
      margin: EdgeInsets.zero,
      color: Color.alphaBlend(
        scheme.primaryContainer.withValues(alpha: 0.35),
        scheme.surface,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.primary, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/schedule/${a.id}'),
        child: Padding(
          padding: AppSpacing.cardPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  // Side by side, or under each other in large text.
                  Expanded(
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: AppSpacing.sm,
                      children: [
                        Text(
                          TodayStrings.next(AppFormat.time(a.startsAt)),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: scheme.primary,
                          ),
                        ),
                        Text(
                          dueLabel(a, widget.now),
                          key: const ValueKey('today-next-due'),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: overdue
                                ? AppColors.of(context).warning
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                patient?.displayName ?? s.patient,
                key: const ValueKey('today-next-name'),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (about.isNotEmpty)
                Text(
                  about,
                  style: theme.textTheme.bodyLarge,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              _Alerts(appointment: a, patient: patient, now: widget.now),
              const SizedBox(height: AppSpacing.md),
              BigActionButton(
                key: ValueKey('start-visit-${a.id}'),
                label: TodayStrings.startVisit,
                icon: Icons.play_arrow,
                onPressed: _busy ? null : _start,
              ),
              if (!arrived || phone.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    if (!arrived)
                      Expanded(
                        child: _SecondButton(
                          key: ValueKey('today-arrived-${a.id}'),
                          icon: Icons.login,
                          label: TodayStrings.arrived,
                          onPressed: _busy ? null : _arrived,
                        ),
                      ),
                    if (!arrived && phone.isNotEmpty)
                      const SizedBox(width: AppSpacing.sm),
                    if (phone.isNotEmpty)
                      Expanded(
                        child: _SecondButton(
                          key: ValueKey('today-call-${a.id}'),
                          icon: Icons.phone_outlined,
                          label: phone == patient?.phone
                              ? TodayStrings.call
                              : TodayStrings.callGuardian,
                          onPressed: _busy ? null : () => _call(phone),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SecondButton extends StatelessWidget {
  const _SecondButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    icon: Icon(icon),
    label: OneLine(label),
  );
}

/// What to know before the patient sits down: that they are here, are under
/// 18, every warning and allergy on record, and what they owe.
class _Alerts extends ConsumerWidget {
  const _Alerts({
    required this.appointment,
    required this.patient,
    required this.now,
  });

  final Appointment appointment;
  final Patient? patient;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentMemberProvider).value?.role;
    final id = appointment.patientId;
    final medical = seesMedicalWarnings(role)
        ? ref.watch(latestMedicalHistoryProvider(id))
        : null;
    final history = medical?.value;
    final balance = (role?.canSeeLedger ?? false)
        ? ref.watch(patientBalanceProvider(id)).value
        : null;
    final flags = history?.redFlags ?? const <RedFlag>[];
    // The two allergies that are red flags have a chip of their own.
    final others = [
      for (final allergy in history?.allergies ?? const <AllergyEntry>[])
        if (!const {
          'penicillin',
          'localanaesthetic',
        }.contains(allergy.allergyGroup?.toLowerCase()))
          allergy.substance,
    ];
    final chips = [
      if (appointment.status != AppointmentStatus.scheduled)
        StatusBadge(
          label: appointmentStatusLabel(appointment.status, context.strings),
          tone: appointmentStatusTone(appointment.status),
        ),
      for (final f in flags)
        StatusBadge(
          key: ValueKey('today-flag-${f.name}'),
          label: redFlagLabel(f),
          tone: BadgeTone.danger,
          icon: Icons.warning_amber_rounded,
        ),
      for (final substance in others)
        StatusBadge(
          key: ValueKey('today-allergy-$substance'),
          label: TodayStrings.allergy(substance),
          tone: BadgeTone.danger,
          icon: Icons.warning_amber_rounded,
        ),
      // Without these, a history that cannot be read, or is still being read,
      // would look like a patient with nothing to warn about.
      if (medical != null && medical.hasError)
        const StatusBadge(
          key: ValueKey('today-history-unread'),
          label: TodayStrings.historyUnread,
          tone: BadgeTone.danger,
          icon: Icons.warning_amber_rounded,
        )
      else if (medical != null && !medical.hasValue)
        const StatusBadge(
          key: ValueKey('today-history-loading'),
          label: TodayStrings.historyLoading,
        )
      else if (medical != null && history == null)
        const StatusBadge(
          key: ValueKey('today-no-history'),
          label: TodayStrings.noHistory,
        ),
      if (patient?.isMinor(now) ?? false)
        const StatusBadge(
          label: 'Minor',
          tone: BadgeTone.info,
          icon: Icons.child_care,
        ),
      if (balance != null && balance > const Money.zero())
        StatusBadge(
          key: const ValueKey('today-owes'),
          label: TodayStrings.owes(AppFormat.money(balance, showPaise: false)),
          tone: BadgeTone.warning,
        ),
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: [
          // A long name of a drug is drawn smaller, never cut short.
          for (final chip in chips)
            FittedBox(fit: BoxFit.scaleDown, child: chip),
        ],
      ),
    );
  }
}
