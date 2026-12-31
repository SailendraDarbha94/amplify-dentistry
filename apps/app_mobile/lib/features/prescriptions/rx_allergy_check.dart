/// The allergy check of a prescription as a whole: every line, whatever way
/// it came into the editor (picked, repeated from an earlier prescription or
/// prepared elsewhere), against the history as it stands now.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';

import 'rx_model.dart';

/// A line that matches a recorded allergy: the medicine as the block dialog
/// names it, and the allergy entries it matches.
typedef LineAllergy = ({Drug drug, List<AllergyEntry> matches});

/// The recorded allergies [line] matches, or null when there are none or the
/// dentist already gave a reason to prescribe it anyway.
///
/// A line is matched like a drug being added ([matchingAllergies]): by its
/// allergy group, its generic name and its brands, those of its entry in
/// [drugsById] and the one on the line. A medicine that is not in the list
/// (typed by hand, or taken off the list since) has the group its names
/// imply.
LineAllergy? allergyOnLine(
  RxLineDraft line, {
  required MedicalHistory? history,
  required Map<String, Drug> drugsById,
}) {
  if ((line.overrideReason ?? '').isNotEmpty) return null;
  final listed = drugsById[line.drugId];
  final brand = (line.brandName ?? '').trim();
  final drug = Drug(
    id: line.drugId ?? '',
    genericName: line.genericName,
    brandNames: [...?listed?.brandNames, if (brand.isNotEmpty) brand],
    strength: line.strength,
    form: line.form,
    category: listed?.category ?? 'other',
    defaultDose: line.dose,
    defaultFrequency: line.frequency,
    defaultDurationDays: line.durationDays,
    route: line.route,
    allergyGroup: listed != null
        ? listed.allergyGroup
        : line.allergyGroup ??
              inferAllergyGroup(line.genericName) ??
              inferAllergyGroup(brand),
  );
  final matches = matchingAllergies(history, drug);
  return matches.isEmpty ? null : (drug: drug, matches: matches);
}
