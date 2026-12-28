import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/appointments/appointment_providers.dart';
import 'package:ampdent_mobile/features/billing/billing_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'accountant_button.dart';
import 'money_model.dart';
import 'money_providers.dart';
import 'money_strings.dart';

/// Takings of one day (today first) or one month: the net amount by payment
/// method, the total, and every payment behind it.
class TakingsTab extends ConsumerStatefulWidget {
  /// Creates the tab.
  const TakingsTab({super.key});

  @override
  ConsumerState<TakingsTab> createState() => _TakingsTabState();
}

class _TakingsTabState extends ConsumerState<TakingsTab>
    with AutomaticKeepAliveClientMixin {
  late MoneySpan _span = MoneySpan.day(ref.read(clockProvider)());

  @override
  bool get wantKeepAlive => true;

  /// Between day and month. The month of the day on show; back from a month
  /// to today when the month holds it, else to the month's first day.
  void _show({required bool month}) {
    if (month == _span.isMonth) return;
    final now = ref.read(clockProvider)();
    setState(() {
      _span = month
          ? MoneySpan.month(_span.from)
          : MoneySpan.day(_span.contains(now) ? now : _span.from);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final now = ref.watch(clockProvider)();
    final payments = ref.watch(spanPaymentsProvider(_span));
    return ListView(
      padding: AppSpacing.screenPadding,
      children: [
        SegmentedButton<bool>(
          key: const ValueKey('money-span'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, label: Text(MoneyStrings.day)),
            ButtonSegment(value: true, label: Text(MoneyStrings.month)),
          ],
          selected: {_span.isMonth},
          onSelectionChanged: (s) => _show(month: s.single),
        ),
        Row(
          children: [
            IconButton(
              key: const ValueKey('money-earlier'),
              tooltip: MoneyStrings.earlier,
              icon: const Icon(Icons.chevron_left),
              onPressed: () => setState(() => _span = _span.shift(-1)),
            ),
            Expanded(
              child: Text(
                _span.isMonth
                    ? DateFormat('MMMM yyyy', 'en_IN').format(_span.from)
                    : AppFormat.weekdayDate(_span.from),
                key: const ValueKey('money-span-label'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              key: const ValueKey('money-later'),
              tooltip: MoneyStrings.later,
              icon: const Icon(Icons.chevron_right),
              onPressed: _span.contains(now)
                  ? null
                  : () => setState(() => _span = _span.shift(1)),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        ...payments.when(
          loading: () => const [Center(child: CircularProgressIndicator())],
          error: (e, _) => [
            ErrorView(
              message: e.toString(),
              onRetry: () => ref.invalidate(spanPaymentsProvider(_span)),
            ),
          ],
          data: (list) => list.isEmpty
              ? const [
                  EmptyState(
                    key: ValueKey('money-no-payments'),
                    icon: Icons.payments_outlined,
                    title: MoneyStrings.noPayments,
                  ),
                ]
              : [
                  _TakingsCard(takings: Takings.of(list)),
                  const SizedBox(height: AppSpacing.md),
                  _PaymentsCard(payments: list, showDate: _span.isMonth),
                ],
        ),
        if (_span.isMonth) ...[
          const SizedBox(height: AppSpacing.md),
          AccountantButton(span: _span),
        ],
        const SizedBox(height: AppSpacing.xxl),
      ],
    );
  }
}

class _TakingsCard extends StatelessWidget {
  const _TakingsCard({required this.takings});

  final Takings takings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SectionCard(
      title: MoneyStrings.total,
      trailing: MoneyText(
        AppFormat.money(takings.total),
        key: const ValueKey('money-total'),
        emphasis: MoneyEmphasis.strong,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final m in takings.methods)
            ListTile(
              key: ValueKey('money-method-${m.name}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(BillingStrings.paymentMethodLabel(m)),
              subtitle: takings.refundedBy(m).isZero
                  ? null
                  : Text(
                      MoneyStrings.refunded(
                        AppFormat.money(takings.refundedBy(m)),
                      ),
                    ),
              trailing: MoneyText(AppFormat.money(takings.net(m))),
            ),
          Text(MoneyStrings.takingsNote, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _PaymentsCard extends ConsumerWidget {
  const _PaymentsCard({required this.payments, required this.showDate});

  final List<Payment> payments;
  final bool showDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final patients =
        ref
            .watch(
              patientsByIdsProvider(
                patientIdsKey(payments.map((p) => p.patientId)),
              ),
            )
            .value ??
        const <String, Patient>{};
    return SectionCard(
      title: '${MoneyStrings.payments} (${payments.length})',
      child: Column(
        children: [
          for (final p in payments)
            ListTile(
              contentPadding: EdgeInsets.zero,
              key: ValueKey('money-payment-${p.id}'),
              title: Text(
                patients[p.patientId]?.displayName ??
                    MoneyStrings.unknownPatient,
              ),
              subtitle: Text(
                [
                  if (showDate) AppFormat.shortDate(p.receivedAt),
                  AppFormat.time(p.receivedAt),
                  BillingStrings.paymentMethodLabel(p.method),
                  if (p.isRefund) BillingStrings.refund,
                ].join(' · '),
              ),
              trailing: MoneyText(
                AppFormat.money(p.isRefund ? -p.amount : p.amount),
              ),
              onTap: () => context.push('/patients/${p.patientId}/billing'),
            ),
        ],
      ),
    );
  }
}
