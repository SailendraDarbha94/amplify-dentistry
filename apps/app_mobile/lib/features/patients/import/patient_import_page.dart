import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart' show SyncWriters;
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'import_check.dart';
import 'import_field.dart';
import 'import_plan.dart';
import 'import_run.dart';
import 'import_strings.dart';

/// Adds a clinic's old patients from a list copied in Excel or Google
/// Sheets: paste, say what each column holds, check, save. Pasting needs no
/// file access and no new package, and nothing leaves the phone.
class PatientImportPage extends ConsumerStatefulWidget {
  /// Creates the page.
  const PatientImportPage({super.key});

  @override
  ConsumerState<PatientImportPage> createState() => _PatientImportPageState();
}

class _PatientImportPageState extends ConsumerState<PatientImportPage> {
  ImportSheet? _sheet;
  List<ImportField?> _fields = const [];
  List<Patient> _existing = const [];
  ImportPlan? _plan;

  /// Shown over the button after saving stopped part of the way.
  String? _stopped;

  /// Only the roles whose dues the server takes. Anyone else's would stay on
  /// this phone, and the clinic would see a patient who owes nothing.
  bool get _mayAddDues => switch (ref.read(currentMemberProvider).value) {
    final member? => SyncWriters.billing.admits(member.role),
    null => false,
  };

  bool get _ready =>
      _fields.contains(ImportField.phone) &&
      (_fields.contains(ImportField.name) ||
          _fields.contains(ImportField.firstName));

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<List<Patient>> _patientsNow() => ref
      .read(patientRepositoryProvider)
      .everyone(ref.read(actorContextProvider).clinicId);

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    final sheet = ImportSheet.read(text);
    if (sheet == null) {
      if (mounted) _say(ImportStrings.nothingPasted);
      return;
    }
    final existing = await _patientsNow();
    if (!mounted) return;
    setState(() {
      _sheet = sheet;
      _stopped = null;
      _existing = existing;
      _fields = [
        for (final f in guessFields(sheet.headings))
          f == ImportField.dues && !_mayAddDues ? null : f,
      ];
      _check();
    });
  }

  void _check() {
    _plan = !_ready
        ? null
        : ImportPlan.of(
            _sheet!,
            _fields,
            clinicId: ref.read(actorContextProvider).clinicId,
            existing: _existing,
            now: ref.read(clockProvider)(),
          );
  }

  /// A field belongs to one column: choosing it here takes it from another.
  void _choose(int column, ImportField? field) => setState(() {
    _fields = [
      for (final (i, f) in _fields.indexed)
        i == column
            ? field
            : f == field
            ? null
            : f,
    ];
    _check();
  });

  Future<void> _save() async {
    final all = _plan!.patients;
    final ok = await ConfirmSheet.show(
      context,
      title: '${ImportStrings.bringIn(all.length)}?',
      message: ImportStrings.confirmMessage,
      confirmLabel: ImportStrings.confirm,
    );
    if (!ok || !mounted) return;
    // The app's own messenger: it still shows once this page is closed.
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _stopped = null);
    final done = await ref.read(importRunProvider.notifier).save(all);
    final finished = done == all.length;
    if (finished || !mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            finished
                ? ImportStrings.done(done)
                : ImportStrings.stoppedAway(done, all.length),
          ),
        ),
      );
    }
    if (!mounted) return;
    if (finished) {
      context.canPop() ? context.pop() : context.go('/patients');
      return;
    }
    final existing = await _patientsNow();
    if (!mounted) return;
    setState(() {
      _existing = existing;
      _stopped = ImportStrings.stopped(done, all.length);
      _check();
    });
  }

  @override
  Widget build(BuildContext context) {
    // Kept alive, so that the role is known when a list is pasted.
    ref.watch(currentMemberProvider);
    final sheet = _sheet;
    final plan = _plan;
    final run = ref.watch(importRunProvider);
    final busy = run != null;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text(ImportStrings.title),
          automaticallyImplyLeading: !busy,
        ),
        body: AbsorbPointer(
          absorbing: busy,
          child: ListView(
            padding: AppSpacing.screenPadding,
            children: [
              if (sheet == null && busy)
                const Text(ImportStrings.stillSaving)
              else if (sheet == null)
                const SectionCard(
                  title: ImportStrings.howTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(ImportStrings.howSteps),
                      SizedBox(height: AppSpacing.md),
                      Text(ImportStrings.howNeeds),
                    ],
                  ),
                )
              else ...[
                _ColumnsCard(
                  sheet: sheet,
                  fields: _fields,
                  mayAddDues: _mayAddDues,
                  onChosen: _choose,
                ),
                const SizedBox(height: AppSpacing.md),
                if (plan == null)
                  const Text(
                    ImportStrings.needNameAndMobile,
                    key: ValueKey('import-need-columns'),
                  )
                else
                  ImportCheck(
                    plan: plan,
                    now: ref.read(clockProvider)(),
                    agesFromToday:
                        _fields.contains(ImportField.age) &&
                        !_fields.contains(ImportField.registeredOn),
                  ),
                const SizedBox(height: AppSpacing.md),
                TextButton.icon(
                  key: const ValueKey('import-paste-again'),
                  icon: const Icon(Icons.content_paste),
                  label: const Text(ImportStrings.pasteAgain),
                  onPressed: _paste,
                ),
              ],
              const SizedBox(height: AppSpacing.xxl),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          minimum: AppSpacing.screenPadding,
          child: sheet == null
              ? BigActionButton(
                  key: const ValueKey('import-paste'),
                  label: ImportStrings.paste,
                  icon: Icons.content_paste,
                  onPressed: busy ? null : _paste,
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_stopped case final text?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: Text(
                          text,
                          style: TextStyle(color: AppColors.of(context).danger),
                        ),
                      ),
                    BigActionButton(
                      key: const ValueKey('import-save'),
                      label: run == null
                          ? ImportStrings.bringIn(plan?.patients.length ?? 0)
                          : ImportStrings.progress(run.done, run.all),
                      icon: Icons.check,
                      loading: busy,
                      onPressed: plan == null || plan.patients.isEmpty
                          ? null
                          : _save,
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// One line per column: its heading, a value from it and what it holds.
class _ColumnsCard extends StatelessWidget {
  const _ColumnsCard({
    required this.sheet,
    required this.fields,
    required this.mayAddDues,
    required this.onChosen,
  });

  final ImportSheet sheet;
  final List<ImportField?> fields;
  final bool mayAddDues;
  final void Function(int column, ImportField? field) onChosen;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: ImportStrings.columnsTitle,
    subtitle: ImportStrings.columnsHint,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, heading) in sheet.headings.indexed)
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      heading.isEmpty ? 'Column ${i + 1}' : heading,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      sheet.sample(i),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: DropdownButton<ImportField?>(
                  key: ValueKey('import-column-$i'),
                  isExpanded: true,
                  value: fields[i],
                  items: [
                    const DropdownMenuItem(child: Text(ImportStrings.notUsed)),
                    for (final f in ImportField.values)
                      if (mayAddDues || f != ImportField.dues)
                        DropdownMenuItem(value: f, child: Text(f.label)),
                  ],
                  onChanged: (f) => onChosen(i, f),
                ),
              ),
            ],
          ),
        if (!mayAddDues) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            ImportStrings.duesNeedRole,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    ),
  );
}
