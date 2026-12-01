import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:test/test.dart';

void main() {
  group('SpokenIdentity', () {
    test('parses what the server sends and drops what is malformed', () {
      expect(
        SpokenIdentity.fromJson(const {'name': ' Ramesh ', 'ageYears': 32}),
        const SpokenIdentity(name: 'Ramesh', ageYears: 32),
      );
      expect(
        SpokenIdentity.fromJson(const {'name': '  ', 'ageYears': null}).isEmpty,
        isTrue,
      );
      expect(SpokenIdentity.fromJson(const {'name': 7}).name, isNull);
      expect(SpokenIdentity.fromJson(const {'ageYears': 32.9}).ageYears, 32);
      expect(SpokenIdentity.fromJson(const {'ageYears': 400}).ageYears, isNull);
      expect(SpokenIdentity.fromJson(const {'ageYears': -1}).ageYears, isNull);
      expect(
        SpokenIdentity.fromJson(const {'ageYears': '32'}).ageYears,
        isNull,
      );
      expect(
        const SpokenIdentity(name: 'Ramesh', ageYears: 32).toJson().keys,
        spokenIdentityKeys,
      );
    });

    test('carries the sex and the mobile number said, when well formed', () {
      final all = SpokenIdentity.fromJson(const {
        'name': 'Ramesh',
        'ageYears': 32,
        'sex': 'male',
        'phone': '9876543210',
      });
      expect(all.sex, Sex.male);
      expect(all.phone, '9876543210');
      expect(all.toJson(), {
        'name': 'Ramesh',
        'ageYears': 32,
        'sex': 'male',
        'phone': '9876543210',
      });
      expect(SpokenIdentity.fromJson(const {'sex': 'female'}).sex, Sex.female);
      expect(SpokenIdentity.fromJson(const {'sex': 'other'}).sex, Sex.other);
      for (final odd in ['unspecified', 'man', '', 7, null]) {
        expect(
          SpokenIdentity.fromJson({'sex': odd}).sex,
          isNull,
          reason: '$odd',
        );
      }
      for (final odd in [
        '98765',
        '1234567890',
        '+919876543210',
        '98765 43210',
        9876543210,
      ]) {
        expect(
          SpokenIdentity.fromJson({'phone': odd}).phone,
          isNull,
          reason: '$odd',
        );
      }
      expect(const SpokenIdentity(sex: Sex.male).isEmpty, isFalse);
      expect(const SpokenIdentity(phone: '9876543210').isEmpty, isFalse);
      // The label names the person; sex and number are not part of it.
      expect(
        const SpokenIdentity(sex: Sex.male, phone: '9876543210').label,
        '',
      );
    });

    test('labels what was said', () {
      expect(
        const SpokenIdentity(name: 'Ramesh', ageYears: 32).label,
        'Ramesh, 32',
      );
      expect(const SpokenIdentity(name: 'Ramesh').label, 'Ramesh');
      expect(const SpokenIdentity(ageYears: 32).label, 'age 32');
      expect(const SpokenIdentity().label, '');
    });

    test('a draft result carries it, and an older server sends none', () {
      final result = DraftResult.fromJson(const {
        'draft': {'note': <String, Object?>{}},
        'questions': <Object?>[],
        'spoken': {'name': 'Ramesh', 'ageYears': 32},
      });
      expect(result.spoken, const SpokenIdentity(name: 'Ramesh', ageYears: 32));
      expect(
        DraftResult.fromJson(const {'draft': <String, Object?>{}})
            .spoken
            .isEmpty,
        isTrue,
      );
      expect(
        DraftResult.fromJson(const {'spoken': 'Ramesh'}).spoken.isEmpty,
        isTrue,
      );
    });
  });

  group('splitName', () {
    test('first name, then the rest, without titles in front', () {
      expect(splitName('Ramesh'), (first: 'Ramesh', last: ''));
      expect(splitName('Ramesh Kumar'), (first: 'Ramesh', last: 'Kumar'));
      expect(splitName('  Mrs.  Sunita   Rao '), (
        first: 'Sunita',
        last: 'Rao',
      ));
      expect(splitName('Venkata Naga Sai'), (
        first: 'Venkata',
        last: 'Naga Sai',
      ));
      expect(splitName('Baby Anita'), (first: 'Anita', last: ''));
      // A title is all there is: kept rather than lost.
      expect(splitName('Baby'), (first: 'Baby', last: ''));
      expect(splitName(''), (first: '', last: ''));
    });
  });

  group('namesAgree', () {
    void agree(String said, String onFile) => expect(
      namesAgree(said, onFile),
      isTrue,
      reason: '"$said" and "$onFile" should agree',
    );
    void differ(String said, String onFile) => expect(
      namesAgree(said, onFile),
      isFalse,
      reason: '"$said" and "$onFile" should differ',
    );

    test('one name may be part of the other', () {
      agree('Ramesh', 'Ramesh Kumar');
      agree('Ramesh Kumar', 'Ramesh');
      agree('Kumar', 'Ramesh Kumar');
      agree('Ramesh Kumar Sharma', 'Ramesh Sharma');
      agree('ramesh  KUMAR', 'Kumar, Ramesh');
    });

    test('different people differ, also inside one family', () {
      differ('Ramesh', 'Test Patient');
      differ('Ramesh', 'Suresh');
      differ('Ramesh', 'Rakesh');
      differ('Ramesh Kumar', 'Suresh Kumar');
      differ('Anita Sharma', 'Sunita Sharma');
      differ('Kiran', 'Karan');
      differ('Krishna', 'Krishnan');
    });

    test('the usual spellings of one name agree', () {
      agree('Shailendra', 'Sailendra');
      agree('Lakshmi', 'Laxmi');
      agree('Geetha', 'Gita');
      agree('Vijay', 'Vijai');
      agree('Mohammed', 'Mohamed');
      agree('Sathya Narayana', 'Satya Narayana');
      agree('Poonam', 'Punam');
      agree('Sandeep', 'Sandip');
      agree('Phani', 'Fani');
      agree('Wasim', 'Vasim');
    });

    test('titles and initials are never the reason to differ', () {
      agree('Mr Ramesh', 'Ramesh Kumar');
      agree('Ramesh', 'Dr. Ramesh');
      agree('Ramesh Kumar', 'R. Kumar');
      agree('R Kumar', 'Ramesh Kumar');
      agree('S Ramesh', 'Ramesh');
      agree('Baby Anita', 'Anita');
      differ('Mrs Sunita', 'Mrs Anita');
    });

    test('a name written as one word or two agrees with itself', () {
      agree('Sri Lakshmi', 'Srilakshmi');
      agree('Vijaya Lakshmi', 'Vijayalakshmi');
      agree('Srilakshmi', 'Sri Lakshmi');
    });

    test('says nothing when a side cannot be compared', () {
      expect(namesAgree('रमेश', 'Ramesh'), isNull);
      expect(namesAgree('Ramesh', 'రమేష్'), isNull);
      expect(namesAgree('', 'Ramesh'), isNull);
      expect(namesAgree('Mr', 'Ramesh'), isNull);
      expect(namesAgree('R', 'Ramesh'), isNull);
    });
  });

  group('patientMismatch', () {
    PatientMismatch? check(
      SpokenIdentity spoken, {
      String fileName = 'Test Patient',
      int? fileAge = 34,
    }) => patientMismatch(spoken, fileName: fileName, fileAgeYears: fileAge);

    test('a different name and age are both named', () {
      final m = check(const SpokenIdentity(name: 'Ramesh', ageYears: 32))!;
      expect(m.parts, {PatientCheckPart.name, PatientCheckPart.age});
      expect(m.partNames, ['name', 'age']);
      expect(m.spoken.label, 'Ramesh, 32');
      expect(m.fileLabel, 'Test Patient, 34');
    });

    test('nothing said, or the same patient, is no mismatch', () {
      expect(check(const SpokenIdentity()), isNull);
      expect(
        check(
          const SpokenIdentity(name: 'Ramesh', ageYears: 34),
          fileName: 'Ramesh Kumar',
        ),
        isNull,
      );
    });

    test('the age may be a year off, not more', () {
      const name = 'Ramesh Kumar';
      for (final said in [33, 34, 35]) {
        expect(
          check(
            SpokenIdentity(name: 'Ramesh', ageYears: said),
            fileName: name,
          ),
          isNull,
          reason: '$said against 34',
        );
      }
      for (final said in [32, 36, 8]) {
        final m = check(
          SpokenIdentity(name: 'Ramesh', ageYears: said),
          fileName: name,
        )!;
        expect(m.parts, {PatientCheckPart.age}, reason: '$said against 34');
      }
    });

    test('an age alone is checked, and skipped when the file has none', () {
      expect(check(const SpokenIdentity(ageYears: 60))!.parts, {
        PatientCheckPart.age,
      });
      expect(check(const SpokenIdentity(ageYears: 60), fileAge: null), isNull);
      final m = check(
        const SpokenIdentity(name: 'Ramesh', ageYears: 60),
        fileAge: null,
      )!;
      expect(m.parts, {PatientCheckPart.name});
      expect(m.fileLabel, 'Test Patient');
    });

    test('a name that cannot be compared is not a mismatch', () {
      expect(check(const SpokenIdentity(name: 'रमेश', ageYears: 34)), isNull);
    });
  });
}
