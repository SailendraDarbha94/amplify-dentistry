import 'package:ampdent_data/ampdent_data.dart' show OldPatient;
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';

import 'import_plan.dart';
import 'import_strings.dart';

/// What bringing in the list would do, before anything is saved: how many
/// patients, the first few as they will look, what stays out and why.
class ImportCheck extends StatelessWidget {
  /// Creates the cards for [plan].
  const ImportCheck({
    super.key,
    required this.plan,
    required this.now,
    required this.agesFromToday,
  });

  /// The checked list.
  final ImportPlan plan;

  /// Reference time for the ages.
  final DateTime now;

  /// Whether the list gives ages without saying when they were true.
  final bool agesFromToday;

  static const int _patientsShown = 3;
  static const int _notesShown = 20;

  @override
  Widget build(BuildContext context) {
    final facts = [
      if (plan.alreadyHere > 0) ImportStrings.alreadyHere(plan.alreadyHere),
      if (!plan.duesNotAdded.isZero)
        ImportStrings.duesNotAdded(AppFormat.money(plan.duesNotAdded)),
      if (!plan.dues.isZero) ImportStrings.dues(AppFormat.money(plan.dues)),
      if (plan.withoutAge > 0) ImportStrings.withoutAge(plan.withoutAge),
      if (plan.childrenWithoutGuardian > 0)
        ImportStrings.withoutGuardian(plan.childrenWithoutGuardian),
      if (agesFromToday) ImportStrings.agesFromToday,
      if (plan.patients.isNotEmpty) ImportStrings.noConsent,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          key: const ValueKey('import-check'),
          title: ImportStrings.checkTitle,
          trailing: Text(ImportStrings.patients(plan.patients.length)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final fact in facts)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text(fact),
                ),
              for (final p in plan.patients.take(_patientsShown))
                _PatientPreview(old: p, now: now),
            ],
          ),
        ),
        ..._notes(
          'import-skipped',
          ImportStrings.skippedTitle,
          ImportStrings.skippedHint,
          plan.skipped,
        ),
        ..._notes(
          'import-shared',
          ImportStrings.sharedTitle,
          ImportStrings.sharedHint,
          plan.sharedMobile,
        ),
        ..._notes(
          'import-left-out',
          ImportStrings.leftOutTitle,
          ImportStrings.leftOutHint,
          plan.leftOut,
        ),
      ],
    );
  }

  static List<Widget> _notes(
    String key,
    String title,
    String hint,
    List<ImportNote> notes,
  ) => [
    if (notes.isNotEmpty) ...[
      const SizedBox(height: AppSpacing.md),
      SectionCard(
        key: ValueKey(key),
        title: '$title (${notes.length})',
        subtitle: hint,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final n in notes.take(_notesShown))
              Text(ImportStrings.row(n.row, n.who, n.text)),
            if (notes.length > _notesShown)
              Text(ImportStrings.more(notes.length - _notesShown)),
          ],
        ),
      ),
    ],
  ];
}

class _PatientPreview extends StatelessWidget {
  const _PatientPreview({required this.old, required this.now});

  final OldPatient old;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final p = old.patient;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.person_outline),
      title: Text(p.displayName),
      subtitle: Text(
        [
          AppFormat.phone(p.phone),
          if (p.hasKnownAge) AppFormat.ageSex(p, now),
          if (p.dateOfBirth case final born?) 'born ${AppFormat.date(born)}',
          if (!old.dues.isZero) 'owes ${AppFormat.money(old.dues)}',
          ?p.notes?.split('\n').first,
        ].join(' · '),
      ),
    );
  }
}
