import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/core/share_files.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'accounts_csv.dart';
import 'money_model.dart';
import 'money_strings.dart';

/// Hands the month's files to the share sheet; replaced in tests.
typedef AccountsSharer = Future<void> Function(
  List<GeneratedFile> files, {
  String? subject,
  String? text,
});

/// See [AccountsSharer].
final Provider<AccountsSharer> accountsSharerProvider =
    Provider<AccountsSharer>((ref) => shareGeneratedFiles);

/// Sends the bills and payments of one month as two spreadsheet files. Only
/// for the roles that get every phone's bills from the server: anyone else's
/// file would hold just their own, and look complete.
class AccountantButton extends ConsumerStatefulWidget {
  /// Creates the button for the month [span].
  const AccountantButton({super.key, required this.span});

  /// The month.
  final MoneySpan span;

  @override
  ConsumerState<AccountantButton> createState() => _AccountantButtonState();
}

class _AccountantButtonState extends ConsumerState<AccountantButton> {
  bool _busy = false;

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      final done = await _export();
      if (done != null && mounted) _say(done);
    } on Object catch (e) {
      const Logger('money').warning('accounts export failed', error: e);
      if (mounted) _say(context.strings.somethingWentWrong);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// Null when it was called off or shared; else what to tell the user.
  Future<String?> _export() async {
    final span = widget.span;
    final ctx = ref.read(actorContextProvider);
    final month = DateFormat('MMMM yyyy', 'en_IN').format(span.from);
    final bills = await ref
        .read(billingRepositoryProvider)
        .invoicesForClinic(ctx.clinicId, from: span.from, to: span.to);
    if (!mounted) return null;
    final ok = await ConfirmSheet.show(
      context,
      title: MoneyStrings.sendMonth(month),
      message: MoneyStrings.accountantMessage(
        unnumbered: bills
            .where((i) => i.status != InvoiceStatus.draft && i.isDraftNumber)
            .length,
        monthRunning: span.contains(ref.read(clockProvider)()),
      ),
      confirmLabel: MoneyStrings.sendFiles,
      icon: Icons.table_chart_outlined,
    );
    if (!ok || !mounted) return null;
    final accounts = await ref
        .read(exportRepositoryProvider)
        .exportAccounts(ctx, from: span.from, to: span.to);
    if (accounts.isEmpty) return MoneyStrings.nothingToSend(month);
    final clinic = await ref
        .read(clinicRepositoryProvider)
        .getClinic(ctx.clinicId);
    final stamp = DateFormat('yyyy-MM').format(span.from);
    GeneratedFile file(String name, String csv) => GeneratedFile(
      name: '$name-$stamp.csv',
      bytes: utf8.encode(csv),
      mimeType: 'text/csv',
    );
    final title = MoneyStrings.accountsTitle(clinic?.name ?? '', month);
    await ref.read(accountsSharerProvider)(
      [
        file('bills', billsCsv(accounts)),
        file('payments', paymentsCsv(accounts)),
      ],
      subject: title,
      text: title,
    );
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(currentMemberProvider).value?.role;
    if (!(role?.canSeeLedger ?? false)) return const SizedBox.shrink();
    return OutlinedButton.icon(
      key: const ValueKey('money-accountant'),
      icon: const Icon(Icons.table_chart_outlined),
      label: const Text(MoneyStrings.sendToAccountant),
      onPressed: _busy ? null : _send,
    );
  }
}
