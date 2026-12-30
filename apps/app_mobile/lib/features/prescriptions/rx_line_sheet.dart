import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'drug_by_hand_sheet.dart';
import 'rx_model.dart';
import 'typed_medicine.dart';

/// Bottom sheet editing one line: strength and form (the list has one of
/// each per drug, the dentist prescribes any), dose, frequency, duration,
/// auto quantity, route and instructions. Returns the edited line or null;
/// Done waits until nothing the prescription needs is empty
/// ([missingOnLine]) and says what is.
class RxLineSheet extends StatefulWidget {
  /// Creates the sheet.
  const RxLineSheet({super.key, required this.initial});

  /// Line to edit.
  final RxLineDraft initial;

  /// Shows the sheet.
  static Future<RxLineDraft?> show(
    BuildContext context, {
    required RxLineDraft initial,
  }) => showModalBottomSheet<RxLineDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => RxLineSheet(initial: initial),
  );

  @override
  State<RxLineSheet> createState() => _RxLineSheetState();
}

class _RxLineSheetState extends State<RxLineSheet> {
  late RxLineDraft _line = widget.initial;
  late final TextEditingController _strength = TextEditingController(
    text: _line.strength,
  );
  late final TextEditingController _dose = TextEditingController(
    text: _line.dose,
  );
  late final TextEditingController _frequency = TextEditingController(
    text: _line.frequency,
  );
  late final TextEditingController _quantity = TextEditingController(
    text: '${_line.effectiveQuantity}',
  );
  late final TextEditingController _instructions = TextEditingController(
    text: _line.instructions,
  );
  late final TextEditingController _brand = TextEditingController(
    text: _line.brandName ?? '',
  );
  late final TextEditingController _route = TextEditingController(
    text: _line.route,
  );
  bool _brandTyped = false;

  @override
  void dispose() {
    _strength.dispose();
    _dose.dispose();
    _frequency.dispose();
    _quantity.dispose();
    _instructions.dispose();
    _brand.dispose();
    _route.dispose();
    super.dispose();
  }

  void _set(RxLineDraft next) {
    setState(() => _line = next);
    if (next.quantity == null) {
      _quantity.text = '${next.effectiveQuantity}';
    }
  }

  /// The brand the sheet opened with is a brand of that strength and form
  /// (`Dolo 650`): it is not printed beside another one. A brand the
  /// dentist typed here stays.
  RxLineDraft _withoutOpeningBrand(RxLineDraft next) {
    if (_brandTyped || _brand.text.isEmpty) return next;
    _brand.clear();
    return next.copyWith(brandName: '');
  }

  void _setStrength(String strength) {
    final same = strength.trim() == _line.strength.trim();
    final next = _line.copyWith(strength: strength);
    _set(same ? next : _withoutOpeningBrand(next));
  }

  /// Another form is taken another way: the dose and the route of the old
  /// one (`1 capsule`, `oral`) are not carried to a syrup or an injection,
  /// and the quantity is counted again.
  void _setForm(DrugForm form) {
    if (form == _line.form) return;
    _dose.text = startingDose(form);
    _route.text = startingRoute(form);
    _set(
      _withoutOpeningBrand(
        _line.copyWith(
          form: form,
          dose: _dose.text,
          route: _route.text,
          clearQuantity: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final theme = Theme.of(context);
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final missing = missingOnLine(_line);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.gutter,
        AppSpacing.lg,
        AppSpacing.gutter,
        AppSpacing.lg + bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${_line.genericUpper} ${_line.strength.trim()}',
              style: theme.textTheme.titleLarge,
            ),
            Text(
              [
                if (drugFormLabel(_line.form).isNotEmpty)
                  drugFormLabel(_line.form),
                _line.isTypedByHand
                    ? MobileStrings.rxTypedByHand
                    : scheduleLabel(_line.schedule),
              ].join(' · '),
              key: const ValueKey('rx-line-facts'),
              style: theme.textTheme.bodySmall,
            ),
            const FormGap(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('rx-strength'),
                    controller: _strength,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(maxTypedStrengthLength),
                    ],
                    decoration: const InputDecoration(
                      labelText: MobileStrings.rxStrength,
                    ),
                    onChanged: _setStrength,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: DrugFormField(
                    key: const ValueKey('rx-form'),
                    value: _line.form,
                    onPick: _setForm,
                  ),
                ),
              ],
            ),
            const FormGap(),
            TextField(
              key: const ValueKey('rx-brand'),
              controller: _brand,
              decoration: InputDecoration(labelText: 'Brand (${s.optional})'),
              onChanged: (v) {
                _brandTyped = true;
                _set(_line.copyWith(brandName: v));
              },
            ),
            const FormGap(),
            TextField(
              key: const ValueKey('rx-dose'),
              controller: _dose,
              decoration: const InputDecoration(labelText: 'Dose'),
              onChanged: (v) => _set(_line.copyWith(dose: v)),
            ),
            const FormGap(),
            Text('Frequency', style: theme.textTheme.labelLarge),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (final f in frequencyPresets)
                  ChoiceChip(
                    key: ValueKey('rx-freq-$f'),
                    label: Text(f),
                    selected: _line.frequency == f,
                    onSelected: (_) {
                      _frequency.text = f;
                      _set(_line.copyWith(frequency: f));
                    },
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const ValueKey('rx-frequency'),
              controller: _frequency,
              decoration: InputDecoration(
                labelText: 'Frequency',
                helperText: frequencyDescription(_line.frequency),
              ),
              onChanged: (v) => _set(_line.copyWith(frequency: v)),
            ),
            const FormGap(),
            Row(
              children: [
                Expanded(
                  child: Text('Duration', style: theme.textTheme.labelLarge),
                ),
                IconButton.filledTonal(
                  key: const ValueKey('rx-duration-minus'),
                  icon: const Icon(Icons.remove),
                  onPressed: _line.durationDays > 1
                      ? () => _set(
                          _line.copyWith(durationDays: _line.durationDays - 1),
                        )
                      : null,
                ),
                SizedBox(
                  width: 72,
                  child: Text(
                    '${_line.durationDays} d',
                    key: const ValueKey('rx-duration'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton.filledTonal(
                  key: const ValueKey('rx-duration-plus'),
                  icon: const Icon(Icons.add),
                  onPressed: () => _set(
                    _line.copyWith(durationDays: _line.durationDays + 1),
                  ),
                ),
              ],
            ),
            const FormGap(),
            TextField(
              key: const ValueKey('rx-quantity'),
              controller: _quantity,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Quantity',
                helperText: _line.quantity == null
                    ? 'Auto: dose x frequency x days'
                    : 'Set by hand',
                suffixIcon: _line.quantity == null
                    ? null
                    : IconButton(
                        tooltip: 'Recompute',
                        icon: const Icon(Icons.refresh),
                        onPressed: () =>
                            _set(_line.copyWith(clearQuantity: true)),
                      ),
              ),
              onChanged: (v) {
                final n = int.tryParse(v.trim());
                if (n != null && n > 0) {
                  setState(() => _line = _line.copyWith(quantity: n));
                }
              },
            ),
            const FormGap(),
            TextField(
              key: const ValueKey('rx-route'),
              controller: _route,
              decoration: const InputDecoration(labelText: 'Route'),
              onChanged: (v) => _set(_line.copyWith(route: v)),
            ),
            const FormGap(),
            TextField(
              key: const ValueKey('rx-instructions'),
              controller: _instructions,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Instructions (${s.optional})',
                hintText: 'After food, avoid alcohol...',
              ),
              onChanged: (v) => _set(_line.copyWith(instructions: v)),
            ),
            const SizedBox(height: AppSpacing.lg),
            if (missing.isNotEmpty) ...[
              Text(
                MobileStrings.rxStillToFill(missing),
                key: const ValueKey('rx-line-missing'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            BigActionButton(
              key: const ValueKey('rx-line-save'),
              label: s.done,
              onPressed: missing.isEmpty
                  ? () => Navigator.of(context).pop(_line)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
