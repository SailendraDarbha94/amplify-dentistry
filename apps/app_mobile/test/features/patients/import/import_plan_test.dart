import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/patients/import/import_field.dart';
import 'package:ampdent_mobile/features/patients/import/import_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 28, 18);

  ImportPlan plan(
    List<String> rows, {
    List<Patient> existing = const [],
    List<ImportField?>? fields,
  }) {
    final sheet = ImportSheet.read(
      rows.map((r) => r.replaceAll('|', '\t')).join('\n'),
    )!;
    return ImportPlan.of(
      sheet,
      fields ?? guessFields(sheet.headings),
      clinicId: 'c',
      existing: existing,
      now: now,
    );
  }

  test('a full row becomes a patient', () {
    final p = plan([
      'File No|Name|Mobile|Age/Sex|City|Date|Balance|Remarks',
      '1204|Asha Devi Rao|9876543210/9123456789|35/F|Pune|05/06/2020|1,500|Ortho',
    ]);
    final old = p.patients.single;
    expect(old.dues, const Money.rupees(1500));
    final patient = old.patient;
    expect(patient.firstName, 'Asha');
    expect(patient.lastName, 'Devi Rao');
    expect(patient.phone, '+919876543210');
    expect(patient.altPhone, '+919123456789');
    expect(patient.sex, Sex.female);
    expect(patient.city, 'Pune');
    expect(patient.notes, 'Old file number: 1204\nOrtho');
    expect(patient.patientNumber, isEmpty, reason: 'the app gives its own');
    // 35 on the first visit, so 41 today.
    expect(patient.ageRecordedAt, DateTime(2020, 6, 5).toUtc());
    expect(patient.ageYears(now)!.floor(), 41);
    expect(patient.createdAt, DateTime(2020, 6, 5).toUtc());
  });

  test('rows without a name or a mobile stay out, by their row number', () {
    final p = plan([
      'Name|Phone',
      'Asha|9876543210',
      '|9123456789',
      'Vikram|022-24112411',
    ]);
    expect(p.patients, hasLength(1));
    expect(p.skipped.map((n) => (n.row, n.who)), [(3, ''), (4, 'Vikram')]);
  });

  test('a cell that is not understood is left out and named', () {
    final p = plan([
      'Name|Phone|Age|DOB|Dues',
      'Asha|9876543210|adult|31/04/1990|-200',
    ]);
    expect(p.patients.single.patient.hasKnownAge, isFalse);
    expect(p.patients.single.dues, const Money.zero());
    expect(p.leftOut, hasLength(3));
    expect(p.withoutAge, 1);
  });

  test('the same person is not added twice; a family is', () {
    final here = plan(['Name|Phone', 'Asha  Rao|9876543210']).patients.single;
    final p = plan(
      [
        'Name|Phone|Dues',
        'ASHA RAO|98765 43210|300',
        'Vikram Rao|9876543210|',
        'Vikram Rao.|9876543210|',
        'राम|9876543210|',
        'علی|9876543210|',
        'حسن|9876543210|',
      ],
      existing: [here.patient],
    );
    expect(p.patients.map((o) => o.patient.displayName), [
      'Vikram Rao',
      'राम',
      'علی',
      'حسن',
    ]);
    expect(p.alreadyHere, 2);
    expect(p.duesNotAdded, const Money.rupees(300));
    expect(p.dues, const Money.zero());
  });

  test('children without a guardian are counted', () {
    final p = plan([
      'Name|Phone|Age|Guardian|Guardian mobile',
      'Leo|9876543210|7||',
      'Meena|9876543210|9|Asha|9123456789',
    ]);
    expect(p.childrenWithoutGuardian, 1);
  });

  test('a list with no headings gets column numbers', () {
    final sheet = ImportSheet.read('Asha\t9876543210\nVikram\t9123456789')!;
    expect(sheet.headings, ['Column 1', 'Column 2']);
    expect(sheet.firstRow, 1);
    expect(guessFields(sheet.headings), [null, null]);
    final p = plan(
      ['Asha|9876543210', 'Vikram|1'],
      fields: [ImportField.name, ImportField.phone],
    );
    expect(p.skipped.single.row, 2);
  });

  test('nothing useful is no sheet', () {
    expect(ImportSheet.read(''), isNull);
    expect(ImportSheet.read('Name\tPhone'), isNull);
  });
}
