import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_messaging/ampdent_messaging.dart' show PhoneNumbers;
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What to do with a new patient whose phone number is already on file.
@immutable
class SamePhoneAnswer {
  /// Use the file of [existing] instead of adding a patient.
  const SamePhoneAnswer.use(Patient this.existing);

  /// Add the new patient: nobody else has the number, or it is another
  /// person who shares it (families often do).
  const SamePhoneAnswer.addNew() : existing = null;

  /// The file chosen instead; null to add the new patient.
  final Patient? existing;
}

/// Active patients reached on [phone] (own, alternate or guardian number),
/// each once, by name.
Future<List<Patient>> patientsOnPhone(WidgetRef ref, String phone) async {
  final normalised = PhoneNumbers.tryNormaliseIndian(phone);
  if (normalised == null) return const [];
  final clinicId = ref.read(actorContextProvider).clinicId;
  final patients = ref.read(patientRepositoryProvider);
  final own = await patients.findByPhone(clinicId, normalised);
  final wards = await patients.findByGuardianPhone(clinicId, normalised);
  final byId = {
    for (final p in [...own, ...wards]) p.id: p,
  };
  return byId.values.toList()
    ..sort((a, b) => a.displayName.compareTo(b.displayName));
}

/// Asks before a patient with [phone] is added, when the clinic already has
/// someone on that number. Two files for one person split the allergies, the
/// balance and the history, and nothing joins them again later. Null when
/// the user backs out to the form.
Future<SamePhoneAnswer?> askAboutSamePhone(
  BuildContext context,
  WidgetRef ref, {
  required String phone,
}) async {
  final found = await patientsOnPhone(ref, phone);
  if (found.isEmpty) return const SamePhoneAnswer.addNew();
  if (!context.mounted) return null;
  final now = ref.read(clockProvider)();
  return showModalBottomSheet<SamePhoneAnswer>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SamePhoneSheet(patients: found, phone: phone, now: now),
  );
}

/// Lists the [patients] already on [phone].
class SamePhoneSheet extends StatelessWidget {
  /// Creates the sheet.
  const SamePhoneSheet({
    super.key,
    required this.patients,
    required this.phone,
    required this.now,
  });

  /// Patients on the number, at least one.
  final List<Patient> patients;

  /// The number as typed.
  final String phone;

  /// Reference time for the ages.
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
        children: [
          Padding(
            padding: AppSpacing.horizontalGutter,
            child: Text(
              'This number is already on file',
              style: theme.textTheme.titleLarge,
            ),
          ),
          Padding(
            padding: AppSpacing.screenPadding,
            child: Text(
              '${AppFormat.phone(PhoneNumbers.tryNormaliseIndian(phone) ?? phone)}. '
              'Open the file if it is the same person.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          for (final p in patients)
            ListTile(
              key: ValueKey('same-phone-${p.id}'),
              leading: const Icon(Icons.person_outline),
              title: Text(p.displayName),
              subtitle: Text(
                [
                  p.patientNumber,
                  if (p.hasKnownAge) AppFormat.ageSex(p, now),
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pop(SamePhoneAnswer.use(p)),
            ),
          Padding(
            padding: AppSpacing.screenPadding,
            child: BigActionButton(
              key: const ValueKey('same-phone-add'),
              label: 'Someone else, add new',
              icon: Icons.person_add_alt_1,
              tonal: true,
              onPressed: () =>
                  Navigator.of(context).pop(const SamePhoneAnswer.addNew()),
            ),
          ),
        ],
      ),
    );
  }
}
