import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/appointments/appointment_form_model.dart'
    show dayKey;
import 'package:ampdent_mobile/features/billing/billing_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'money_check.dart';
import 'money_model.dart';
import 'money_strings.dart';

/// The day's payments by method, to compare with the cash box and the bank
/// at closing time. "It matches" records the check ([MoneyCheck]); a payment
/// taken later asks for a new one. Test key: `takings-check-sheet`.
class TakingsCheckSheet extends ConsumerStatefulWidget {
  /// Creates the sheet for the [payments] of [day].
  const TakingsCheckSheet({
    super.key,
    required this.day,
    required this.payments,
  });

  /// The local day.
  final DateTime day;

  /// Its payments and refunds.
  final List<Payment> payments;

  /// Opens the sheet over the whole app.
  static Future<void> show(
    BuildContext context, {
    required DateTime day,
    required List<Payment> payments,
  }) => showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => TakingsCheckSheet(day: day, payments: payments),
  );

  @override
  ConsumerState<TakingsCheckSheet> createState() => _TakingsCheckSheetState();
}

class _TakingsCheckSheetState extends ConsumerState<TakingsCheckSheet> {
  bool _busy = false;

  Future<void> _matches(Money total) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final failed = context.strings.somethingWentWrong;
    final ctx = ref.read(actorContextProvider);
    try {
      await ref
          .read(clinicRepositoryProvider)
          .setSetting(
            ctx,
            SettingKeys.moneyCheck,
            MoneyCheck(
              day: dayKey(widget.day),
              total: total,
              checkedBy: ctx.actorId,
              checkedAt: ref.read(clockProvider)(),
            ).toJsonText(),
          );
      if (mounted) navigator.pop();
    } on Object catch (e) {
      const Logger('money').warning('money check not saved', error: e);
      messenger.showSnackBar(SnackBar(content: Text(failed)));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final takings = Takings.of(widget.payments);
    return SingleChildScrollView(
      key: const ValueKey('takings-check-sheet'),
      padding: AppSpacing.screenPadding.copyWith(top: 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            MoneyStrings.checkTitle(AppFormat.weekdayDate(widget.day)),
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(MoneyStrings.checkHint, style: theme.textTheme.bodyMedium),
          const SizedBox(height: AppSpacing.lg),
          for (final m in takings.methods) ...[
            AmountRow(
              key: ValueKey('takings-check-${m.name}'),
              label: BillingStrings.paymentMethodLabel(m),
              amount: AppFormat.money(takings.net(m)),
              emphasis: MoneyEmphasis.strong,
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          const Divider(),
          const SizedBox(height: AppSpacing.md),
          AmountRow(
            label: MoneyStrings.total,
            amount: AppFormat.money(takings.total),
            emphasis: MoneyEmphasis.strong,
          ),
          const SizedBox(height: AppSpacing.xl),
          BigActionButton(
            key: const ValueKey('takings-check-ok'),
            label: MoneyStrings.checkOk,
            icon: Icons.check,
            loading: _busy,
            onPressed: () => _matches(takings.total),
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton(
            key: const ValueKey('takings-check-payments'),
            onPressed: () {
              Navigator.of(context).pop();
              context.push('/money');
            },
            child: const OneLine(MoneyStrings.checkPayments),
          ),
        ],
      ),
    );
  }
}
