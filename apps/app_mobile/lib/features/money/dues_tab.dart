import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/appointments/appointment_providers.dart';
import 'package:ampdent_mobile/features/recall/patient_messenger.dart'
    show linkLauncherProvider;
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'money_model.dart';
import 'money_providers.dart';
import 'money_strings.dart';

/// Everyone who owes the clinic, the largest amount first, with a call
/// button. A tap opens the patient's billing page to take the payment.
class DuesTab extends ConsumerWidget {
  /// Creates the tab.
  const DuesTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(clinicDuesProvider)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            ErrorView(message: e.toString(), onRetry: () => retryDues(ref)),
        data: (dues) => dues.isEmpty
            ? const EmptyState(
                key: ValueKey('money-no-dues'),
                icon: Icons.task_alt_outlined,
                title: MoneyStrings.noDues,
              )
            : _DuesList(dues: dues),
      );
}

class _DuesList extends ConsumerWidget {
  const _DuesList({required this.dues});

  final List<PatientDue> dues;

  Future<void> _call(BuildContext context, WidgetRef ref, String phone) async {
    final messenger = ScaffoldMessenger.of(context);
    final opened = await ref.read(linkLauncherProvider)(
      Uri(scheme: 'tel', path: phone),
    );
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text(MoneyStrings.couldNotCall)),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(clockProvider)();
    final patients =
        ref
            .watch(
              patientsByIdsProvider(
                patientIdsKey(dues.map((d) => d.patientId)),
              ),
            )
            .value ??
        const <String, Patient>{};
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
      itemCount: dues.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: AppSpacing.screenPadding,
            child: SectionCard(
              title: MoneyStrings.totalOwed,
              subtitle: MoneyStrings.patients(dues.length),
              child: MoneyText(
                AppFormat.money(dues.map((d) => d.amount).total),
                key: const ValueKey('money-total-owed'),
                emphasis: MoneyEmphasis.hero,
              ),
            ),
          );
        }
        final due = dues[index - 1];
        final patient = patients[due.patientId];
        final days = due.daysOld(now);
        return ListTile(
          key: ValueKey('money-due-${due.patientId}'),
          leading: IconButton(
            key: ValueKey('money-call-${due.patientId}'),
            tooltip: MoneyStrings.call,
            icon: const Icon(Icons.call_outlined),
            onPressed: patient == null
                ? null
                : () => _call(context, ref, patient.messagingPhone(now)),
          ),
          title: Text(patient?.displayName ?? MoneyStrings.unknownPatient),
          subtitle: Text(
            days == null
                ? MoneyStrings.onAccount
                : MoneyStrings.openBills(due.openInvoices, days),
          ),
          trailing: MoneyText(
            AppFormat.money(due.amount),
            emphasis: MoneyEmphasis.strong,
          ),
          onTap: () => context.push('/patients/${due.patientId}/billing'),
        );
      },
    );
  }
}
