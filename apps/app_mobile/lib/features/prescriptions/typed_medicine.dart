/// Medicines outside the drug list: one the dentist types by hand, and what
/// a line starts with when the list has nothing to fill in.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:flutter/foundation.dart';

import 'rx_model.dart';

/// Longest generic name taken from the keyboard.
const int maxTypedNameLength = 80;

/// Longest strength taken from the keyboard.
const int maxTypedStrengthLength = 40;

/// A form's name in full, for the form picker (`drugFormLabel` is the short
/// tag of a line).
String drugFormName(DrugForm form) => switch (form) {
  DrugForm.tablet => 'Tablet',
  DrugForm.capsule => 'Capsule',
  DrugForm.syrup => 'Syrup',
  DrugForm.suspension => 'Suspension',
  DrugForm.injection => 'Injection',
  DrugForm.mouthwash => 'Mouthwash',
  DrugForm.gel => 'Gel',
  DrugForm.ointment => 'Ointment',
  DrugForm.paste => 'Paste',
  DrugForm.drops => 'Drops',
  DrugForm.varnish => 'Varnish',
  DrugForm.toothpaste => 'Toothpaste',
  DrugForm.other => 'Other',
};

/// The dose a line starts with when only its form is known: one unit of a
/// counted form, and nothing for the rest, which the dentist types.
String startingDose(DrugForm form) => switch (form) {
  DrugForm.tablet => '1 tablet',
  DrugForm.capsule => '1 capsule',
  _ => '',
};

/// The route a line starts with when only its form is known; empty where
/// the form does not settle it (an injection, drops).
String startingRoute(DrugForm form) => switch (form) {
  DrugForm.tablet ||
  DrugForm.capsule ||
  DrugForm.syrup ||
  DrugForm.suspension => 'oral',
  DrugForm.mouthwash ||
  DrugForm.gel ||
  DrugForm.ointment ||
  DrugForm.paste ||
  DrugForm.varnish ||
  DrugForm.toothpaste => 'topical',
  DrugForm.injection || DrugForm.drops || DrugForm.other => '',
};

/// What the dentist chose to prescribe: an entry of the drug list, or a
/// medicine typed by hand ([typedMedicine]).
@immutable
class DrugPick {
  /// Creates a choice.
  const DrugPick(this.drug, {this.inList = true});

  /// The medicine, as the allergy check and the line need it. One typed by
  /// hand that is in no list is never stored and has no id.
  final Drug drug;

  /// Whether [drug] is an entry of the list, or the same generic in another
  /// strength or form: its line then keeps the entry's id, and with it the
  /// schedule tag and the cautions the list knows.
  final bool inList;

  /// The line the editor opens for this choice.
  RxLineDraft startLine({DateTime? at}) =>
      RxLineDraft.fromDrug(drug, at: at, inList: inList);
}

final RegExp _spaces = RegExp(r'\s+');

String _tidy(String text) => text.trim().replaceAll(_spaces, ' ');

/// Groups `inferAllergyGroup` names that no medicine belongs to.
const Set<String> _notMedicineGroups = {'latex', 'food'};

/// The medicine the dentist typed by hand: [name], [strength] and [form]
/// are prescribed as typed. Nothing clinical is filled in for it: the line
/// starts with no frequency and no days, and with a dose only where the
/// form counts units.
///
/// When [name] is the generic name of an entry of [list], it is that
/// medicine in another strength or form, so the entry's schedule, allergy
/// group and cautions come along (the entry itself when strength and form
/// are the list's). Otherwise the app knows only the name: the allergy
/// group is the one the name implies (`inferAllergyGroup`, which knows
/// common Indian brands), so `Novamox` still stops for a patient allergic
/// to penicillin, and there are no pregnancy or paediatric cautions.
DrugPick typedMedicine({
  required String name,
  required String strength,
  required DrugForm form,
  required Iterable<Drug> list,
}) {
  final generic = _tidy(name);
  final typedStrength = _tidy(strength);
  final sameGeneric = [
    for (final d in list)
      if (_tidy(d.genericName).toLowerCase() == generic.toLowerCase()) d,
  ];
  if (sameGeneric.isNotEmpty) {
    for (final d in sameGeneric) {
      if (d.form == form &&
          _tidy(d.strength).toLowerCase() == typedStrength.toLowerCase()) {
        return DrugPick(d);
      }
    }
    final known = sameGeneric.first;
    return DrugPick(
      Drug(
        id: known.id,
        clinicId: known.clinicId,
        genericName: known.genericName,
        strength: typedStrength,
        form: form,
        schedule: known.schedule,
        scheduleEffectiveFrom: known.scheduleEffectiveFrom,
        category: known.category,
        defaultDose: startingDose(form),
        defaultFrequency: '',
        defaultDurationDays: 0,
        route: startingRoute(form),
        allergyGroup: known.allergyGroup,
        pregnancyCaution: known.pregnancyCaution,
        pediatricCaution: known.pediatricCaution,
      ),
    );
  }
  final group = inferAllergyGroup(generic);
  return DrugPick(
    Drug(
      id: '',
      genericName: generic,
      strength: typedStrength,
      form: form,
      category: 'other',
      defaultDose: startingDose(form),
      defaultFrequency: '',
      defaultDurationDays: 0,
      route: startingRoute(form),
      allergyGroup: _notMedicineGroups.contains(group) ? null : group,
    ),
    inList: false,
  );
}

/// What [line] still needs before it can go on a prescription, as the
/// names of its fields: a strength, a dose, a frequency, and the number of
/// days unless it is a single dose.
List<String> missingOnLine(RxLineDraft line) => [
  if (line.strength.trim().isEmpty) 'strength',
  if (line.dose.trim().isEmpty) 'dose',
  if (line.frequency.trim().isEmpty) 'frequency',
  if (line.durationDays < 1 && !isSingleDose(line.frequency)) 'days',
];
