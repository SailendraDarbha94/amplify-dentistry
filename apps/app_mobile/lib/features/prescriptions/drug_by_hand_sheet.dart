import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'typed_medicine.dart';

/// The form picker of a prescription line: every [DrugForm] by its full
/// name.
class DrugFormField extends StatelessWidget {
  /// Creates the picker.
  const DrugFormField({super.key, required this.value, required this.onPick});

  /// Form on show.
  final DrugForm value;

  /// Called with the form the dentist picks.
  final ValueChanged<DrugForm> onPick;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<DrugForm>(
    initialValue: value,
    isExpanded: true,
    decoration: const InputDecoration(labelText: MobileStrings.rxForm),
    items: [
      // Beside the strength there is room for half a line: a long name is
      // drawn smaller, never cut.
      for (final f in DrugForm.values)
        DropdownMenuItem(value: f, child: OneLine(drugFormName(f))),
    ],
    onChanged: (f) {
      if (f != null) onPick(f);
    },
  );
}

/// Bottom sheet for a medicine the drug list lacks: the dentist types its
/// generic name and strength and picks its form. Returns the medicine
/// ([typedMedicine]) or null; dose, frequency and days follow on the line
/// sheet, and the editor checks the name against recorded allergies first.
class DrugByHandSheet extends StatefulWidget {
  /// Creates the sheet.
  const DrugByHandSheet({super.key, required this.drugs, this.name = ''});

  /// Active drug list: a typed generic name that is in it keeps the
  /// entry's schedule and cautions.
  final List<Drug> drugs;

  /// What was in the search field, to start the name with.
  final String name;

  /// Shows the sheet and returns the typed medicine or null.
  static Future<DrugPick?> show(
    BuildContext context, {
    required List<Drug> drugs,
    String name = '',
  }) => showModalBottomSheet<DrugPick>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => DrugByHandSheet(drugs: drugs, name: name),
  );

  @override
  State<DrugByHandSheet> createState() => _DrugByHandSheetState();
}

class _DrugByHandSheetState extends State<DrugByHandSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.name.trim(),
  );
  final TextEditingController _strength = TextEditingController();
  DrugForm _form = DrugForm.tablet;

  @override
  void dispose() {
    _name.dispose();
    _strength.dispose();
    super.dispose();
  }

  bool get _complete =>
      _name.text.trim().length >= 2 && _strength.text.trim().isNotEmpty;

  void _next() => Navigator.of(context).pop(
    typedMedicine(
      name: _name.text,
      strength: _strength.text,
      form: _form,
      list: widget.drugs,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final theme = Theme.of(context);
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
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
              MobileStrings.rxTypeMedicine,
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              MobileStrings.rxTypedMedicineNote,
              key: const ValueKey('by-hand-note'),
              style: theme.textTheme.bodySmall,
            ),
            const FormGap(),
            TextField(
              key: const ValueKey('by-hand-name'),
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              inputFormatters: [
                LengthLimitingTextInputFormatter(maxTypedNameLength),
              ],
              decoration: const InputDecoration(
                labelText: MobileStrings.rxGenericName,
                helperText: MobileStrings.rxGenericNameHelper,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const FormGap(),
            TextField(
              key: const ValueKey('by-hand-strength'),
              controller: _strength,
              inputFormatters: [
                LengthLimitingTextInputFormatter(maxTypedStrengthLength),
              ],
              decoration: const InputDecoration(
                labelText: MobileStrings.rxStrength,
                hintText: MobileStrings.rxStrengthHint,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const FormGap(),
            DrugFormField(
              key: const ValueKey('by-hand-form'),
              value: _form,
              onPick: (f) => setState(() => _form = f),
            ),
            const SizedBox(height: AppSpacing.lg),
            BigActionButton(
              key: const ValueKey('by-hand-next'),
              label: s.next,
              onPressed: _complete ? _next : null,
            ),
          ],
        ),
      ),
    );
  }
}
