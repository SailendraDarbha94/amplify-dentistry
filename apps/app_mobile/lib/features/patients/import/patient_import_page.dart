import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'import_check.dart';
import 'import_field.dart';
import 'import_plan.dart';
import 'import_strings.dart';

/// Adds a clinic's old patients from a list copied in Excel or Google
/// Sheets: paste, say what each column holds, check, save. Pasting needs no
/// file access and no new package, and nothing leaves the phone.
class PatientImportPage extends ConsumerStatefulWidget {
  /// Creates the page.
  const PatientImportPage({super.key});

  /// Patients saved in one transaction. Small, so that the app stays usable
  /// and little is lost when it is closed half way.
  static const int batchSize = 25;

  @override
  ConsumerState<PatientImportPage> createState() => _PatientImportPageState();
}

class _PatientImportPageState extends ConsumerState<PatientImportPage> {
  ImportSheet? _sheet;
  List<ImportField?> _fields = const [];
  List<Patient> _existing = const [];
  ImportPlan? _plan;

  /// Patients saved so far while saving; null otherwise.
  int? _saved;

  /// Shown over the button after saving stopped part of the way.
  String? _stopped;

  bool get _mayAddDues =>
      ref.read(currentMemberProvider).value?.role.canSeeLedger ?? false;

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
    final patients = ref.read(patientRepositoryProvider);
    final ctx = ref.read(actorContextProvider);
    var done = 0;
    setState(() {
      _saved = 0;
      _stopped = null;
    });
    try {
      while (done < all.length) {
        final batch = all.skip(done).take(PatientImportPage.batchSize).toList();
        await patients.addOldPatients(
          ctx,
          batch,
          duesReason: ImportStrings.duesReason,
        );
        done += batch.length;
        if (!mounted) return;
        setState(() => _saved = done);
      }
      _say(ImportStrings.done(done));
      context.canPop() ? context.pop() : context.go('/patients');
    } on Object catch (error, stackTrace) {
      const Logger('patients.import')
          .error('import stopped', error: error, stackTrace: stackTrace);
      if (!mounted) return;
      _existing = await _patientsNow();
      if (!mounted) return;
      setState(() {
        _stopped = ImportStrings.stopped(done, all.length);
        _check();
      });
    } finally {
      if (mounted) setState(() => _saved = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Kept alive, so that the role is known when a list is pasted.
    ref.watch(currentMemberProvider);
    final sheet = _sheet;
    final plan = _plan;
    final saved = _saved;
    final busy = saved != null;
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
              if (sheet == null)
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
                  onPressed: _paste,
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
                      label: saved == null
                          ? ImportStrings.bringIn(plan?.patients.length ?? 0)
                          : ImportStrings.progress(
                              saved,
                              plan!.patients.length,
                            ),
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
