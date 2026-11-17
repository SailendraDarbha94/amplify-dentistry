import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `18%  ·  ITC` or `5%  ·  no ITC`, as the history lists a rate.
String gstRateLabel(GstRate rate) =>
    '${AppFormat.percent(rate.ratePercent)}'
    '${rate.inputTaxCreditAllowed ? '  ·  ITC' : '  ·  no ITC'}';

/// Cosmetic dentistry options: 18% with input tax credit, or the 5% without
/// ITC reading effective 22 Sep 2025 (clinic's call; see
/// docs/research/04-compliance-pricing-gtm.md).
enum CosmeticGstOption {
  /// 18% with ITC.
  standard18(18, true),

  /// 5% without ITC.
  concessional5(5, false);

  const CosmeticGstOption(this.percent, this.itc);

  /// Rate percent.
  final int percent;

  /// Whether ITC is allowed.
  final bool itc;

  /// Picks the option matching a rate, null when neither.
  static CosmeticGstOption? from(GstRate? rate) {
    if (rate == null) return null;
    for (final o in values) {
      if (o.percent == rate.ratePercent &&
          o.itc == rate.inputTaxCreditAllowed) {
        return o;
      }
    }
    return null;
  }
}

/// GST rate table with history and the cosmetic 18/5 toggle. It shows the
/// shared [gstRateTableProvider], the table invoices and estimates are
/// charged from, and writes through `ClinicRepository.setGstRate`: a rate
/// set for a date replaces its class's row on that date. The toggle and Add
/// rate both take today as today in India ([indianDateOf]), so on one
/// Indian day they replace the same row.
class GstRatesPage extends ConsumerWidget {
  /// Creates the page.
  const GstRatesPage({super.key});

  Future<void> _set(WidgetRef ref, GstRate rate) async {
    await ref
        .read(clinicRepositoryProvider)
        .setGstRate(ref.read(actorContextProvider), rate);
  }

  Future<void> _setCosmetic(WidgetRef ref, CosmeticGstOption option) => _set(
    ref,
    GstRate(
      gstClass: GstClass.cosmeticTaxable,
      ratePercent: option.percent,
      inputTaxCreditAllowed: option.itc,
      // Today in India, the day Add rate opens on: a change at 01:00 IST is
      // today's and replaces today's row, never the previous day's.
      effectiveFrom: indianDateOf(ref.read(clockProvider)()),
    ),
  );

  Future<void> _addRate(
    BuildContext context,
    WidgetRef ref,
    GstClass gstClass,
    List<GstRate> history,
  ) async {
    final rate = await showDialog<GstRate>(
      context: context,
      builder: (_) => _AddRateDialog(
        gstClass: gstClass,
        history: history,
        now: ref.read(clockProvider)(),
      ),
    );
    if (rate != null) await _set(ref, rate);
  }

  Widget _card(
    BuildContext context,
    WidgetRef ref,
    GstRateTable table,
    GstClass cls,
    DateTime now,
  ) {
    final history = [
      for (final r in table.rates)
        if (r.gstClass == cls) r,
    ];
    return _RateCard(
      gstClass: cls,
      rates: history,
      current: table.rateAt(cls, at: now),
      // Exempt health care is 0% by law (Notification 12/2017 entry 74): a
      // line that is taxable belongs in another class, not at another rate.
      onAdd: cls == GstClass.exemptHealthcare
          ? null
          : () => _addRate(context, ref, cls, history),
      onCosmetic: cls == GstClass.cosmeticTaxable
          ? (o) => _setCosmetic(ref, o)
          : null,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.strings;
    final rates = ref.watch(gstRateTableProvider);
    final clinic = ref.watch(currentClinicProvider).value;
    final now = ref.watch(clockProvider)();
    return Scaffold(
      appBar: AppBar(title: Text('${s.gst} rates')),
      body: rates.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(message: e.toString()),
        data: (table) => ListView(
          padding: AppSpacing.screenPadding,
          children: [
            if (clinic != null && !clinic.isGstRegistered)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Not GST registered'),
                  subtitle: const Text(
                    'Invoices print as receipts without tax. Add a GSTIN in '
                    'Clinic profile once registered; rates below apply then.',
                  ),
                ),
              ),
            for (final cls in GstClass.values) ...[
              const SizedBox(height: AppSpacing.md),
              _card(context, ref, table, cls, now),
            ],
          ],
        ),
      ),
    );
  }
}

class _RateCard extends StatelessWidget {
  const _RateCard({
    required this.gstClass,
    required this.rates,
    required this.current,
    this.onAdd,
    this.onCosmetic,
  });

  final GstClass gstClass;
  final List<GstRate> rates;
  final GstRate? current;
  final VoidCallback? onAdd;
  final ValueChanged<CosmeticGstOption>? onCosmetic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sorted = rates.toList()
      ..sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));
    return SectionCard(
      title: gstClass.description,
      subtitle: 'SAC/HSN ${gstClass.defaultCode}',
      trailing: StatusBadge(
        key: ValueKey('gst-current-${gstClass.name}'),
        label: current == null ? '-' : AppFormat.percent(current!.ratePercent),
        tone: current == null || current!.ratePercent == 0
            ? BadgeTone.neutral
            : BadgeTone.info,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (onCosmetic != null) ...[
            SegmentedButton<CosmeticGstOption>(
              key: const ValueKey('gst-cosmetic-toggle'),
              segments: const [
                ButtonSegment(
                  value: CosmeticGstOption.standard18,
                  label: Text('18% with ITC'),
                ),
                ButtonSegment(
                  value: CosmeticGstOption.concessional5,
                  label: Text('5% no ITC'),
                ),
              ],
              selected: {
                if (CosmeticGstOption.from(current) != null)
                  CosmeticGstOption.from(current)!,
              },
              emptySelectionAllowed: true,
              onSelectionChanged: (set) {
                if (set.isNotEmpty) onCosmetic!(set.first);
              },
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          Text('History', style: theme.textTheme.labelLarge),
          const SizedBox(height: AppSpacing.xs),
          if (sorted.isEmpty)
            Text('No rate recorded', style: theme.textTheme.bodySmall),
          for (final r in sorted)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'From ${AppFormat.date(r.effectiveFrom)}',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  Text(gstRateLabel(r), style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          if (onAdd != null) ...[
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              key: ValueKey('gst-add-${gstClass.name}'),
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: const Text('Add rate from a date'),
            ),
          ],
        ],
      ),
    );
  }
}

class _AddRateDialog extends StatefulWidget {
  const _AddRateDialog({
    required this.gstClass,
    required this.history,
    required this.now,
  });

  final GstClass gstClass;

  /// The class's rows, to say which one the picked date replaces.
  final List<GstRate> history;

  /// The clock's now: the dialog opens on its date in India.
  final DateTime now;

  @override
  State<_AddRateDialog> createState() => _AddRateDialogState();
}

class _AddRateDialogState extends State<_AddRateDialog> {
  final TextEditingController _percent = TextEditingController();
  bool _itc = true;

  /// Today in India, the day the cosmetic toggle dates a change by, so a
  /// rate from today replaces the row the toggle sets. Not the device's
  /// local date, which differs on a phone set to another time zone.
  late final DateTime _today = _pickerDate(indianDateOf(widget.now));

  /// The picked day, as the date picker holds one: local midnight of it.
  late DateTime _from = _today;
  String? _error;

  /// [date]'s calendar date at local midnight, the form the date picker
  /// takes and gives, whatever zone [date] is in.
  static DateTime _pickerDate(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  /// The picked day as stored: UTC midnight of that date.
  DateTime get _effectiveFrom =>
      DateTime.utc(_from.year, _from.month, _from.day);

  /// The class's row on the picked date, which saving replaces.
  GstRate? get _replaced {
    for (final r in widget.history) {
      if (r.effectiveFrom.isAtSameMomentAs(_effectiveFrom)) return r;
    }
    return null;
  }

  @override
  void dispose() {
    _percent.dispose();
    super.dispose();
  }

  void _submit() {
    final n = num.tryParse(_percent.text.trim());
    if (n == null || n < 0 || n > 28) {
      setState(() => _error = 'Enter a rate between 0 and 28');
      return;
    }
    Navigator.of(context).pop(
      GstRate(
        gstClass: widget.gstClass,
        ratePercent: n,
        inputTaxCreditAllowed: _itc,
        effectiveFrom: _effectiveFrom,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final replaced = _replaced;
    return AlertDialog(
      title: Text(widget.gstClass.description),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('gst-rate-percent'),
            controller: _percent,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Rate (%)',
              errorText: _error,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Input tax credit allowed'),
            value: _itc,
            onChanged: (v) => setState(() => _itc = v),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Effective from'),
            subtitle: Text(AppFormat.date(_from)),
            trailing: const Icon(Icons.calendar_today_outlined),
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _from,
                firstDate: DateTime(2017, 7, 1),
                lastDate: DateTime(_today.year + 1),
              );
              if (picked != null) setState(() => _from = picked);
            },
          ),
          if (replaced != null)
            Text(
              MobileStrings.gstRateReplaces(
                gstRateLabel(replaced),
                AppFormat.date(replaced.effectiveFrom),
              ),
              key: const ValueKey('gst-rate-replaces'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
        FilledButton(
          key: const ValueKey('gst-rate-save'),
          onPressed: _submit,
          child: Text(s.save),
        ),
      ],
    );
  }
}
