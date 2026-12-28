import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/patients/import/import_field.dart';
import 'package:ampdent_mobile/features/patients/import/import_values.dart';
import 'package:ampdent_mobile/features/patients/import/sheet_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 28, 18);

  group('parseSheet', () {
    test('reads cells copied from a spreadsheet', () {
      expect(
        parseSheet(
          'Name\tPhone\tAddress\r\nAsha Rao\t98765 43210\t"12, MG Road\n'
          'Pune ""Camp"""\r\n\t\t\r\nVikram\t9123456789\r\n',
        ),
        [
          ['Name', 'Phone', 'Address'],
          ['Asha Rao', '98765 43210', '12, MG Road Pune "Camp"'],
          ['', '', ''],
          ['Vikram', '9123456789', ''],
        ],
      );
    });

    test('reads the text of a CSV file, commas or semicolons', () {
      expect(parseSheet('\uFEFFName,Phone\n"Rao, Asha",9876543210'), [
        ['Name', 'Phone'],
        ['Rao, Asha', '9876543210'],
      ]);
      expect(parseSheet('Name;Phone\nAsha, Rao;1').last, ['Asha, Rao', '1']);
    });

    test('a quote inside a cell is only a quote', () {
      expect(parseSheet('5" scar\tx').single, ['5" scar', 'x']);
      expect(parseSheet('  \n\t\n'), isEmpty);
    });

    test('a quote that never closes keeps to its own cell', () {
      const list =
          'Asha\t9876543210\t"Shanti Niwas\n'
          'Vikram\t9123456789\t"Green Villa\n'
          'Meena\t9123456780\tPune';
      expect(parseSheet(list), [
        ['Asha', '9876543210', '"Shanti Niwas'],
        ['Vikram', '9123456789', '"Green Villa'],
        ['Meena', '9123456780', 'Pune'],
      ]);
    });
  });

  test('headings are matched as clinics write them, each field once', () {
    expect(
      guessFields([
        'S.No',
        'PATIENT NAME',
        'Mob. No.',
        'Phone',
        'Age/Sex',
        "Father's Name",
        'D.O.B',
        'Balance',
      ]),
      [
        null,
        ImportField.name,
        ImportField.phone,
        null,
        ImportField.age,
        ImportField.guardianName,
        ImportField.dateOfBirth,
        ImportField.dues,
      ],
    );
  });

  group('dates', () {
    DateTime? read(String text, [DateOrder order = DateOrder.dayFirst]) =>
        readDate(text, order, now: now);

    test('are read day first, with names, year first and with a time', () {
      expect(read('03/04/1990'), DateTime.utc(1990, 4, 3));
      expect(read('3-4-90'), DateTime.utc(1990, 4, 3));
      expect(read('5.6.25'), DateTime.utc(2025, 6, 5));
      expect(read('12-Jan-1985'), DateTime.utc(1985, 1, 12));
      expect(read('12 January 1985'), DateTime.utc(1985, 1, 12));
      expect(read('1985-01-12T00:00:00'), DateTime.utc(1985, 1, 12));
      expect(read('12/01/1985 10:30'), DateTime.utc(1985, 1, 12));
    });

    test('that cannot be are not guessed', () {
      for (final text in ['31/04/1990', '1/1/2027', 'abc', '1990', '45292']) {
        expect(read(text), isNull, reason: text);
      }
      expect(read('12 Foo 1985'), isNull);
    });

    test('are month first only when the whole column says so', () {
      expect(dateOrderOf(['03/04/1990', '12/31/1990']), DateOrder.monthFirst);
      expect(dateOrderOf(['03/04/1990', '31/12/1990']), DateOrder.dayFirst);
      expect(dateOrderOf(['31/12/1990', '12/31/1990']), DateOrder.dayFirst);
      expect(dateOrderOf(['03/04/1990']), DateOrder.dayFirst);
      expect(
        read('03/04/1990', DateOrder.monthFirst),
        DateTime.utc(1990, 3, 4),
      );
    });
  });

  test('ages, alone or with the sex', () {
    expect(readAge('35'), (years: 35, sex: null));
    expect(readAge('35 yrs'), (years: 35, sex: null));
    expect(readAge('35/M'), (years: 35, sex: Sex.male));
    expect(readAge('42 Y / F'), (years: 42, sex: Sex.female));
    expect(readAge('6 months'), (years: 0.5, sex: null));
    for (final text in ['8m', '350', 'adult', '-3', '35/X']) {
      expect(readAge(text), isNull, reason: text);
    }
  });

  test('mobiles, one or two in a cell', () {
    expect(readMobiles('98765 43210 / 09123456789'), [
      '+919876543210',
      '+919123456789',
    ]);
    expect(readMobiles('9876543210.0'), ['+919876543210']);
    expect(readMobiles('98765 43210 9123456789'), [
      '+919876543210',
      '+919123456789',
    ]);
    expect(readMobiles('+91 98765 43210'), ['+919876543210']);
    expect(readMobiles('98765432101'), isEmpty);
    expect(readMobiles('9.88E+09'), isEmpty);
    expect(readMobiles('022-24112411'), isEmpty);
  });

  test('old dues; a minus is not guessed', () {
    expect(readDues('₹1,500.50'), const Money.paise(150050));
    expect(readDues('Rs. 1500/-'), const Money.rupees(1500));
    expect(readDues('1500'), const Money.rupees(1500));
    expect(readDues('nil'), const Money.zero());
    expect(readDues('-'), const Money.zero());
    expect(readDues('-200'), isNull);
    expect(readDues('some'), isNull);
    expect(readDues('9' * 20), isNull);
  });
}
