import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/appointments/appointment_form_model.dart'
    show dayKey;
import 'package:ampdent_mobile/features/appointments/appointment_providers.dart'
    show dayAppointmentsProvider;
import 'package:ampdent_mobile/features/appointments/reminders_model.dart';
import 'package:ampdent_mobile/features/billing/billing_providers.dart'
    show billableStagesProvider;
import 'package:ampdent_mobile/features/billing/invoice_draft.dart';
import 'package:ampdent_mobile/features/money/money_check.dart';
import 'package:ampdent_mobile/features/money/money_model.dart';
import 'package:ampdent_mobile/features/money/takings_check_sheet.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'today_kpis.dart';
import 'today_providers.dart';
import 'today_sheets.dart';
import 'today_strings.dart';

/// Finished work of one patient that is on no bill.
typedef Unbilled = ({String patientId, Money amount});

/// What a new bill opened now would charge before tax for [stages]: finished
/// work and the stages reached, as the bill page ticks them by itself.
Money unbilledAmount(Iterable<BillableStage> stages) => stages
    .where((s) => s.isStage || s.procedure.status == ProcedureStatus.completed)
    .map((s) => s.fee - s.discount)
    .total;

/// Patients treated today whose finished work is on no bill, the largest
/// amount first; null while it is being read. A patient's older work counts
/// too, so the amount is the one the bill opens with.
final Provider<List<Unbilled>?> unbilledTodayProvider =
    Provider<List<Unbilled>?>((ref) {
      final procedures = ref.watch(todaysProceduresProvider).value;
      final appointments = ref.watch(todaysAppointmentsProvider).value;
      if (procedures == null || appointments == null) return null;
      final treated = {
        for (final p in procedures) p.patientId,
        for (final a in appointments)
          if (a.status == AppointmentStatus.completed) a.patientId,
      };
      final out = <Unbilled>[];
      for (final id in treated) {
        final stages = ref.watch(billableStagesProvider(id)).value;
        if (stages == null) return null;
        final amount = unbilledAmount(stages);
        if (amount > const Money.zero()) {
          out.add((patientId: id, amount: amount));
        }
      }
      return out..sort((a, b) => b.amount.compareTo(a.amount));
    });

/// What is left before the clinic closes: work without a bill, tomorrow's
/// reminders and the day's money against the cash box. A line is ticked when
/// it is done and is left out when there is nothing of it today. The money
/// lines are for the members who may see the ledger.
class BeforeYouClose extends ConsumerWidget {
  /// Creates the section.
  const BeforeYouClose({super.key, required this.now});

  /// The time it is drawn for.
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentMemberProvider).value?.role;
    final money = role?.canSeeLedger ?? false;
    final lines = [
      if (money) ?_billing(context, ref),
      ?_reminders(context, ref),
      if (money) ?_takings(context, ref),
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final done = lines.where((l) => l.done).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: AppSpacing.xxl),
        Row(
          children: [
            Expanded(
              child: Text(
                TodayStrings.beforeYouClose,
                style: theme.textTheme.titleMedium,
              ),
            ),
            Text(
              TodayStrings.doneOf(done, lines.length),
              key: const ValueKey('today-close-count'),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        ...lines,
      ],
    );
  }

  _CloseLine? _billing(BuildContext context, WidgetRef ref) {
    final unbilled = ref.watch(unbilledTodayProvider);
    if (unbilled == null) return null;
    if (unbilled.isEmpty) {
      final worked = ref.watch(todaysProceduresProvider).value ?? const [];
      return worked.isEmpty
          ? null
          : const _CloseLine(
              key: ValueKey('today-close-billing'),
              icon: Icons.receipt_long_outlined,
              text: TodayStrings.allBilled,
              done: true,
            );
    }
    final amount = AppFormat.money(
      unbilled.map((u) => u.amount).total,
      showPaise: false,
    );
    if (unbilled.length > 1) {
      return _CloseLine(
        key: const ValueKey('today-close-billing'),
        icon: Icons.receipt_long_outlined,
        text: TodayStrings.patientsNotBilled(unbilled.length, amount),
        action: TodayStrings.open,
        onTap: () => showTodaySheet(context, const UnbilledSheet()),
      );
    }
    final id = unbilled.single.patientId;
    final patient = ref.watch(patientsByIdProvider(id)).value?[id];
    return _CloseLine(
      key: const ValueKey('today-close-billing'),
      icon: Icons.receipt_long_outlined,
      text: TodayStrings.notBilled(
        patient?.displayName ?? context.strings.patient,
        amount,
      ),
      action: TodayStrings.bill,
      onTap: () => context.push(_newBill(id)),
    );
  }

  _CloseLine? _reminders(BuildContext context, WidgetRef ref) {
    const day = ReminderDay.tomorrow;
    final booked = ref
        .watch(dayAppointmentsProvider(dayKey(day.dayFrom(now))))
        .value;
    if (booked == null) return null;
    final list = remindable(booked, now);
    if (list.isEmpty) return null;
    final left = notReminded(list, day);
    return _CloseLine(
      key: const ValueKey('today-close-reminders'),
      icon: Icons.notifications_outlined,
      text: left == 0 ? TodayStrings.allReminded : TodayStrings.remind(left),
      done: left == 0,
      action: TodayStrings.open,
      onTap: () => context.push('/schedule/reminders'),
    );
  }

  _CloseLine? _takings(BuildContext context, WidgetRef ref) {
    final payments = [
      for (final p
          in ref.watch(monthPaymentsProvider).value ?? const <Payment>[])
        if (sameLocalDay(p.receivedAt, now)) p,
    ];
    final check = ref.watch(moneyCheckProvider);
    if (payments.isEmpty || check.isLoading) return null;
    final total = Takings.of(payments).total;
    final amount = AppFormat.money(total, showPaise: false);
    final done = check.value?.covers(now, total) ?? false;
    return _CloseLine(
      key: const ValueKey('today-close-takings'),
      icon: Icons.payments_outlined,
      text: done
          ? TodayStrings.takingsChecked(amount)
          : TodayStrings.takings(amount),
      done: done,
      action: TodayStrings.check,
      onTap: () =>
          TakingsCheckSheet.show(context, day: now, payments: payments),
    );
  }
}

String _newBill(String patientId) => '/patients/$patientId/billing/invoice/new';

/// One thing to do. The whole line is the button; a line that is done keeps
/// it, without the word, to look at the page behind it again.
class _CloseLine extends StatelessWidget {
  const _CloseLine({
    super.key,
    required this.icon,
    required this.text,
    this.action,
    this.onTap,
    this.done = false,
  });

  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onTap;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return MergeSemantics(
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSpacing.minTapTarget),
          child: Row(
            children: [
              Icon(
                done ? Icons.check_circle : icon,
                color: done ? AppColors.of(context).success : scheme.primary,
                semanticLabel: done ? 'Done' : null,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: Text(text, style: theme.textTheme.bodyLarge)),
              if (action != null && !done) ...[
                const SizedBox(width: AppSpacing.sm),
                Text(
                  action!,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.primary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The patients behind "3 patients not billed", each with a "Bill" button.
/// Test key: `unbilled-sheet`, buttons `bill-<patientId>`.
class UnbilledSheet extends ConsumerWidget {
  /// Creates the sheet.
  const UnbilledSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unbilled = ref.watch(unbilledTodayProvider) ?? const <Unbilled>[];
    final patients =
        ref
            .watch(
              patientsByIdProvider(
                patientIdsKey(unbilled.map((u) => u.patientId)),
              ),
            )
            .value ??
        const {};
    return Column(
      key: const ValueKey('unbilled-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: AppSpacing.horizontalGutter,
          child: Text(
            TodayStrings.notBilledTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final u in unbilled)
                ListTile(
                  key: ValueKey('unbilled-${u.patientId}'),
                  title: Text(
                    patients[u.patientId]?.displayName ??
                        context.strings.patient,
                  ),
                  subtitle: Text(AppFormat.money(u.amount, showPaise: false)),
                  trailing: FilledButton.tonal(
                    key: ValueKey('bill-${u.patientId}'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      context.push(_newBill(u.patientId));
                    },
                    child: const Text(TodayStrings.bill),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
