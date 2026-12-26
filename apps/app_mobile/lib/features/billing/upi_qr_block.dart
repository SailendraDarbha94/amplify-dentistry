import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'billing_strings.dart';
import 'qr_code_view.dart';

/// What the payment sheet shows for UPI: a QR the patient scans with their
/// own UPI app, for exactly [amount] to the clinic's UPI id, with [note]
/// (the invoice number) as the payment's remark. The clinic's phone only
/// shows the code; nothing tells the app that money arrived, so the sheet
/// is still saved by hand once the payment shows.
///
/// No QR is drawn for an amount that could not be saved: none or zero, or
/// more than [max] (the invoice balance). A clinic without a UPI id gets a
/// pointer to the setting instead.
class UpiQrBlock extends StatelessWidget {
  /// Creates the block.
  const UpiQrBlock({
    super.key,
    required this.clinic,
    required this.amount,
    this.max,
    this.note,
  });

  /// The clinic paid; null while it loads.
  final Clinic? clinic;

  /// Amount typed so far; null when it does not parse.
  final Money? amount;

  /// Most the payment may be, when it settles an invoice.
  final Money? max;

  /// Remark carried with the payment.
  final String? note;

  /// The link the QR carries, or null when there is none to show.
  String? get link {
    final c = clinic;
    final a = amount;
    if (c == null || !hasUpiId(c.upiVpa)) return null;
    if (a == null || a <= const Money.zero()) return null;
    if (max != null && a > max!) return null;
    return upiPayLink(vpa: c.upiVpa!, payeeName: c.name, amount: a, note: note);
  }

  @override
  Widget build(BuildContext context) {
    final c = clinic;
    if (c == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    if (!hasUpiId(c.upiVpa)) {
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: Text(
          BillingStrings.upiNotConfigured,
          key: const ValueKey('pay-upi-missing'),
          style: TextStyle(color: AppColors.of(context).warning),
        ),
      );
    }
    final vpa = c.upiVpa!.trim();
    final data = link;
    final tooMuch = amount != null && max != null && amount! > max!;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (data == null)
                Text(
                  tooMuch
                      ? BillingStrings.upiQrAmountTooHigh
                      : BillingStrings.upiQrNeedsAmount,
                  key: const ValueKey('pay-upi-no-qr'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                )
              else ...[
                Text(
                  BillingStrings.scanToPay(AppFormat.money(amount!)),
                  key: const ValueKey('pay-upi-amount'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                QrCodeView(
                  key: const ValueKey('pay-upi-qr'),
                  data: data,
                  semanticLabel: BillingStrings.upiQrLabel(
                    AppFormat.money(amount!),
                    vpa,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  BillingStrings.upiScanHint,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ],
              LabeledValue(
                key: const ValueKey('pay-upi-vpa'),
                label: BillingStrings.payTo,
                value: vpa,
                trailing: IconButton(
                  key: const ValueKey('pay-upi-copy'),
                  tooltip: BillingStrings.copyUpiId,
                  icon: const Icon(Icons.copy_outlined),
                  onPressed: () => Clipboard.setData(ClipboardData(text: vpa)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
