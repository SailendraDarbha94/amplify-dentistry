import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/prescriptions/rx_allergy_check.dart';
import 'package:ampdent_mobile/features/prescriptions/rx_model.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_env.dart';

MedicalHistory _allergicTo(String substance) => MedicalHistory(
  id: 'mh',
  clinicId: testClinicId,
  patientId: testPatientId,
  recordedAt: DateTime.utc(2026, 10, 25),
  recordedBy: testDentistId,
  allergies: [AllergyEntry(substance: substance)],
  createdAt: DateTime.utc(2026, 10, 25),
);

RxLineDraft _line(
  String generic, {
  String? drugId,
  String? brand,
  String? reason,
}) => RxLineDraft(
  drugId: drugId,
  genericName: generic,
  brandName: brand,
  strength: '500 mg',
  form: DrugForm.capsule,
  dose: '1 capsule',
  frequency: '1-1-1',
  durationDays: 5,
  route: 'oral',
  overrideReason: reason,
);

const _amoxicillin = Drug(
  id: 'amox',
  genericName: 'Amoxicillin',
  brandNames: ['Mox', 'Novamox'],
  strength: '500 mg',
  form: DrugForm.capsule,
  category: 'antibiotic',
  defaultDose: '1 capsule',
  defaultFrequency: '1-1-1',
  defaultDurationDays: 5,
  route: 'oral',
  allergyGroup: AllergyGroups.penicillin,
);

void main() {
  bool blocks(RxLineDraft line, MedicalHistory? history) =>
      allergyOnLine(
        line,
        history: history,
        drugsById: const {'amox': _amoxicillin},
      ) !=
      null;

  test('a listed drug is matched by group, name and the list\'s brands', () {
    final line = _line('AMOXICILLIN', drugId: 'amox');
    expect(blocks(line, _allergicTo('Augmentin')), isTrue);
    expect(blocks(line, _allergicTo('Novamox')), isTrue);
    expect(blocks(line, _allergicTo('Ibuprofen')), isFalse);
    expect(blocks(line, null), isFalse);
  });

  test('a line whose drug is in no list has the group its names imply', () {
    expect(blocks(_line('Novamox'), _allergicTo('Penicillin')), isTrue);
    expect(
      blocks(_line('AMOXICILLIN', drugId: 'gone'), _allergicTo('Penicillin')),
      isTrue,
    );
    expect(
      blocks(
        _line('Some antibiotic', brand: 'Augmentin'),
        _allergicTo('Penicillin'),
      ),
      isTrue,
    );
    expect(blocks(_line('Vitamin C'), _allergicTo('Penicillin')), isFalse);
  });

  test('a reason already given is not asked for again', () {
    expect(
      blocks(
        _line('AMOXICILLIN', drugId: 'amox', reason: 'Tolerated in 2024'),
        _allergicTo('Penicillin'),
      ),
      isFalse,
    );
  });
}
