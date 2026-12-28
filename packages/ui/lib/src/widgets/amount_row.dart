import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';
import 'money_text.dart';

/// One line of a bill: what it is on the left, the amount on the right.
/// Amounts in rows under each other share a right edge, so a column of them
/// is added up at a glance.
class AmountRow extends StatelessWidget {
  /// Creates a line.
  const AmountRow({
    super.key,
    required this.label,
    required this.amount,
    this.emphasis = MoneyEmphasis.normal,
    this.amountKey,
  });

  /// What the amount is; wraps when it is long, the amount never does.
  final String label;

  /// Formatted amount, e.g. `₹5,500.00`.
  final String amount;

  /// Weight of the amount. Anything above [MoneyEmphasis.normal] makes the
  /// label a heading as well: the total of the bill.
  final MoneyEmphasis emphasis;

  /// Key of the [MoneyText].
  final Key? amountKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = emphasis != MoneyEmphasis.normal;
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: heading
                  ? theme.textTheme.titleMedium
                  : theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          MoneyText(
            amount,
            key: amountKey,
            emphasis: emphasis,
            color: theme.colorScheme.onSurface,
          ),
        ],
      ),
    );
  }
}
