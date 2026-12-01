/// Choosing the file for a dictation started from the home screen: the
/// patients the name said aloud can mean, and a way to search for anyone
/// else. The dentist always picks; the app never does.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/appointments/patient_picker_sheet.dart';
import 'package:ampdent_mobile/features/patients/patient_form_model.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dantai_session.dart';
import 'dantai_strings.dart';

/// The patients offered for the home-screen dictation.
@immutable
class PatientCandidates {
  /// Creates a result.
  const PatientCandidates({
    required this.spoken,
    this.patients = const [],
    this.similarOnly = false,
    this.more = 0,
  });

  /// Who the dentist named.
  final SpokenIdentity spoken;

  /// The files that name can mean, best first.
  final List<Patient> patients;

  /// No name on file agrees; [patients] have look-alike names.
  final bool similarOnly;

  /// Further matches not listed.
  final int more;
}

/// Who the home-screen dictation can be about. The names on file are
/// compared on the phone ([matchPatients]); among the matches, patients of
/// the age that was said come first.
final patientCandidatesProvider = FutureProvider.autoDispose<PatientCandidates>(
  (ref) async {
    final spoken = ref.watch(
      dantaiSessionProvider(null).select((s) => s.spoken),
    );
    final clinicId = ref.watch(currentClinicIdProvider);
    final name = spoken.name;
    if (name == null || clinicId == null) {
      return PatientCandidates(spoken: spoken);
    }
    final repo = ref.watch(patientRepositoryProvider);
    final matches = matchPatients(name, await repo.activeNames(clinicId));
    final patients = [for (final id in matches.ids) ?await repo.getById(id)];
    final age = spoken.ageYears;
    final now = ref.read(clockProvider)();
    bool ofThatAge(Patient p) {
      final onFile = p.ageYears(now)?.floor();
      return age != null &&
          onFile != null &&
          (age - onFile).abs() <= patientCheckAgeTolerance;
    }

    return PatientCandidates(
      spoken: spoken,
      patients: [
        ...patients.where(ofThatAge),
        ...patients.where((p) => !ofThatAge(p)),
      ],
      similarOnly: matches.similarOnly,
      more: matches.more,
    );
  },
);

/// The new-patient form as far as the dictation fills it: the name split
/// into first name and the rest, and the age, sex and mobile number when
/// they were said. The dentist checks it, adds what is missing (a guardian
/// for a child) and saves; dantAI never creates a patient itself.
PatientFormData newPatientFormFrom(SpokenIdentity spoken) {
  final name = splitName(spoken.name ?? '');
  return PatientFormData(
    firstName: name.first,
    lastName: name.last,
    approxAgeYears: spoken.ageYears,
    sex: spoken.sex ?? Sex.unspecified,
    phone: spoken.phone ?? '',
  );
}

/// "Whose file is this?": the matches as large rows, a search for anyone
/// else, and a new patient for someone who has no file.
class PatientPickCard extends ConsumerWidget {
  /// Creates the card; [onPick] receives the patient chosen and [onNew]
  /// what was said about a patient to add. While [enabled] is false (the
  /// microphone is on, a draft is being written) nothing can be chosen.
  const PatientPickCard({
    super.key,
    required this.onPick,
    required this.onNew,
    required this.enabled,
  });

  /// The dentist chose this patient's file.
  final ValueChanged<Patient> onPick;

  /// The dentist wants a new file for the person named.
  final ValueChanged<SpokenIdentity> onNew;

  /// Whether a choice can be made now.
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(patientCandidatesProvider).value;
    if (found == null) return const SizedBox.shrink();
    final now = ref.watch(clockProvider)();
    return SectionCard(
      key: const ValueKey('dantai-pick'),
      title: DantaiStrings.pickTitle,
      subtitle: DantaiStrings.pickSummary(
        found.spoken,
        matches: found.patients.length,
        similarOnly: found.similarOnly,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final p in found.patients)
            ListTile(
              key: ValueKey('dantai-pick-${p.id}'),
              contentPadding: EdgeInsets.zero,
              minVerticalPadding: AppSpacing.sm,
              leading: CircleAvatar(
                child: Text(p.displayName.characters.first),
              ),
              title: Text(p.displayName),
              subtitle: Text(
                '${p.patientNumber}  ·  ${AppFormat.ageSex(p, now)}',
              ),
              trailing: const Icon(Icons.chevron_right),
              enabled: enabled,
              onTap: () => onPick(p),
            ),
          if (found.more > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(DantaiStrings.pickMore(found.more)),
            ),
          OutlinedButton.icon(
            key: const ValueKey('dantai-pick-search'),
            icon: const Icon(Icons.search),
            label: const Text(DantaiStrings.pickSearch),
            onPressed: enabled
                ? () async {
                    final patient = await PatientPickerSheet.show(context);
                    if (patient != null) onPick(patient);
                  }
                : null,
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            key: const ValueKey('dantai-pick-new'),
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text(DantaiStrings.pickNew),
            onPressed: enabled ? () => onNew(found.spoken) : null,
          ),
        ],
      ),
    );
  }
}
