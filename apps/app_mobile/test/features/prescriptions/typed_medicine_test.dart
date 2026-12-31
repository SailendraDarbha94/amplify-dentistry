// A medicine the drug list lacks, typed by hand: what the app takes from
// the name, what it leaves to the dentist, and what a line needs before it
// can go on a prescription.

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/features/prescriptions/rx_model.dart';
import 'package:ampdent_mobile/features/prescriptions/typed_medicine.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:flutter_test/flutter_test.dart';

final List<Drug> _list = dentalDrugMaster.map(drugFromSeed).toList();
final Drug _amox = _list.firstWhere((d) => d.id == seedId('drug', 'AMOX-500'));
final DateTime _now = DateTime.utc(2026, 12, 30, 9);

MedicalHistory _allergicTo(String substance, {String? group}) => MedicalHistory(
  id: 'mh-1',
  clinicId: 'clinic-1',
  patientId: 'patient-1',
  recordedAt: _now,
  recordedBy: 'member-1',
  allergies: [AllergyEntry(substance: substance, allergyGroup: group)],
  createdAt: _now,
);

void main() {
  group('typedMedicine', () {
    test('a name the list lacks is prescribed as typed, with nothing '
        'clinical filled in', () {
      final pick = typedMedicine(
        name: '  rabeprazole   sodium ',
        strength: ' 20 mg ',
        form: DrugForm.tablet,
        list: _list,
      );
      expect(pick.inList, isFalse);
      expect(pick.drug.genericName, 'rabeprazole sodium');
      expect(pick.drug.strength, '20 mg');
      expect(pick.drug.allergyGroup, isNull);
      expect(pick.drug.pregnancyCaution, isFalse);
      expect(pick.drug.pediatricCaution, isFalse);

      final line = pick.startLine(at: _now);
      expect(line.drugId, isNull);
      expect(line.isTypedByHand, isTrue);
      expect(line.brandName, isNull);
      expect(line.dose, '1 tablet');
      expect(line.frequency, isEmpty);
      expect(line.durationDays, 0);
      expect(line.route, 'oral');
      expect(missingOnLine(line), ['frequency', 'days']);

      final stored = line
          .copyWith(frequency: '1-0-0', durationDays: 5)
          .toLine(at: _now);
      expect(stored.drugId, isNull);
      expect(stored.genericName, 'RABEPRAZOLE SODIUM');
      expect(stored.strength, '20 mg');
      expect(stored.quantity, 5);
      expect(PrescriptionLine.fromJson(stored.toJson()).drugId, isNull);
    });

    test('the name alone still stops for a recorded allergy', () {
      // Ampicillin is in no list; the patient's entry names the group only.
      final ampicillin = typedMedicine(
        name: 'Ampicillin',
        strength: '500 mg',
        form: DrugForm.capsule,
        list: _list,
      );
      expect(ampicillin.inList, isFalse);
      expect(ampicillin.drug.allergyGroup, AllergyGroups.penicillin);
      expect(
        allergyMatches(
          _allergicTo('Penicillin', group: AllergyGroups.penicillin),
          ampicillin.drug,
        ),
        hasLength(1),
      );
      expect(ampicillin.startLine().allergyGroup, AllergyGroups.penicillin);

      // A brand typed as the name, against an entry typed with no group.
      final brand = typedMedicine(
        name: 'Zifi',
        strength: '200 mg',
        form: DrugForm.tablet,
        list: _list,
      );
      expect(brand.drug.allergyGroup, AllergyGroups.cephalosporin);
      expect(allergyMatches(_allergicTo('Cefixime'), brand.drug), hasLength(1));

      // The typed name itself is what the patient is allergic to.
      final named = typedMedicine(
        name: 'Carbamazepine',
        strength: '200 mg',
        form: DrugForm.tablet,
        list: _list,
      );
      expect(named.drug.allergyGroup, isNull);
      expect(
        allergyMatches(_allergicTo('carbamazepine'), named.drug),
        hasLength(1),
      );
      expect(allergyMatches(_allergicTo('Ibuprofen'), named.drug), isEmpty);
    });

    test('no medicine is put in the latex or the food group', () {
      final pick = typedMedicine(
        name: 'Milk of magnesia',
        strength: '400 mg/5 mL',
        form: DrugForm.suspension,
        list: _list,
      );
      expect(inferAllergyGroup('Milk of magnesia'), 'food');
      expect(pick.drug.allergyGroup, isNull);
    });

    test("a generic name of the list keeps the entry's id, schedule, "
        'allergy group and cautions in another strength or form', () {
      final pick = typedMedicine(
        name: 'amoxicillin',
        strength: '125 mg/5 mL',
        form: DrugForm.syrup,
        list: _list,
      );
      expect(pick.inList, isTrue);
      expect(pick.drug.id, _amox.id);
      expect(pick.drug.genericName, 'Amoxicillin');
      expect(pick.drug.strength, '125 mg/5 mL');
      expect(pick.drug.form, DrugForm.syrup);
      expect(pick.drug.schedule, _amox.schedule);
      expect(pick.drug.allergyGroup, AllergyGroups.penicillin);
      expect(pick.drug.pregnancyCaution, _amox.pregnancyCaution);
      expect(pick.drug.pediatricCaution, _amox.pediatricCaution);

      // The capsule's dose, frequency and days are not carried to a syrup.
      final line = pick.startLine(at: _now);
      expect(line.drugId, _amox.id);
      expect(line.isTypedByHand, isFalse);
      expect(line.brandName, isNull);
      expect(line.dose, isEmpty);
      expect(line.frequency, isEmpty);
      expect(line.durationDays, 0);
      expect(missingOnLine(line), ['dose', 'frequency', 'days']);
    });

    test('the same name, strength and form as the list is the entry', () {
      final pick = typedMedicine(
        name: 'AMOXICILLIN',
        strength: '500 MG',
        form: DrugForm.capsule,
        list: _list,
      );
      expect(pick.inList, isTrue);
      expect(pick.drug, same(_amox));
      expect(pick.startLine(at: _now).frequency, _amox.defaultFrequency);
    });

    test('a typed line keeps a schedule tag that the list knows a date '
        'for', () {
      for (final seed in dentalDrugMaster) {
        final typed = typedMedicine(
          name: seed.genericName,
          strength: 'another strength',
          form: DrugForm.other,
          list: _list,
        );
        final listed = _list.firstWhere(
          (d) => d.genericName == seed.genericName,
        );
        expect(
          typed.startLine(at: _now).schedule,
          RxLineDraft.fromDrug(listed, at: _now).schedule,
          reason: seed.code,
        );
      }
    });
  });

  group('a line', () {
    test('takes another strength and form and stays the same drug', () {
      final line = RxLineDraft.fromDrug(_amox, at: _now);
      final changed = line.copyWith(
        strength: ' 250 mg ',
        form: DrugForm.tablet,
      );
      expect(changed.drugId, _amox.id);
      expect(changed.allergyGroup, AllergyGroups.penicillin);
      expect(changed.schedule, line.schedule);
      expect(changed.dose, line.dose);
      final stored = changed.toLine(at: _now);
      expect(stored.strength, '250 mg');
      expect(stored.form, DrugForm.tablet);
      expect(stored.drugId, _amox.id);
    });

    test('needs a strength, a dose, a frequency and days', () {
      final line = RxLineDraft.fromDrug(_amox, at: _now);
      expect(missingOnLine(line), isEmpty);
      expect(missingOnLine(line.copyWith(strength: '  ')), ['strength']);
      expect(missingOnLine(line.copyWith(dose: '')), ['dose']);
      expect(missingOnLine(line.copyWith(frequency: ' ')), ['frequency']);
      expect(missingOnLine(line.copyWith(durationDays: 0)), ['days']);
    });

    test('of the list starts with nothing missing: one with no days is a '
        'single dose, which needs none', () {
      expect(_list.where((d) => d.defaultDurationDays == 0), isNotEmpty);
      for (final drug in _list) {
        expect(
          missingOnLine(RxLineDraft.fromDrug(drug, at: _now)),
          isEmpty,
          reason: drug.genericName,
        );
      }
    });

    test('typed by hand is repeated as typed', () {
      final typed = typedMedicine(
        name: 'Rabeprazole',
        strength: '20 mg',
        form: DrugForm.tablet,
        list: _list,
      ).startLine(at: _now).copyWith(frequency: '1-0-0', durationDays: 5);
      final rx = RxDraft(lines: [typed]).toPrescription(
        id: 'rx-1',
        clinicId: 'clinic-1',
        patientId: 'patient-1',
        prescriber: ClinicMember(
          id: 'member-1',
          clinicId: 'clinic-1',
          displayName: 'Dr. A. Rao',
          role: ClinicRole.ownerDentist,
          registrationNumber: 'A-12345',
          phone: '+919000000002',
          createdAt: _now,
          updatedAt: _now,
        ),
        verificationCode: 'ABC234',
        now: _now,
      );
      final repeat = RxDraft.repeatOf(
        rx,
        drugs: {for (final d in _list) d.id: d},
        at: _now,
      ).lines.single;
      expect(repeat.isTypedByHand, isTrue);
      expect(repeat.genericName, 'RABEPRAZOLE');
      expect(repeat.strength, '20 mg');
      expect(repeat.frequency, '1-0-0');
      expect(repeat.durationDays, 5);
    });
  });

  test('every form has a name of its own for the picker', () {
    final names = DrugForm.values.map(drugFormName).toSet();
    expect(names, hasLength(DrugForm.values.length));
    expect(names.every((n) => n.isNotEmpty), isTrue);
  });
}
