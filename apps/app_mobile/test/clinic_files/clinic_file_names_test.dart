import 'package:ampdent_mobile/core/clinic_files/clinic_file_names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a stored path is cut at the store folder it points into', () {
    const photo = 'clinics/c1/patients/p1/images/i1.jpg';
    expect(storeRelativePath(photo), photo);
    expect(storeRelativePath('/data/user/0/app/files/ampdent/$photo'), photo);
    expect(
      storeRelativePath(
        '/var/mobile/Containers/Data/Application/A-1/Documents/'
        'signatures/s1.png',
      ),
      'signatures/s1.png',
    );
    expect(
      storeRelativePath('licences/l1-17300000.jpg'),
      'licences/l1-17300000.jpg',
    );
  });

  test('a path that points anywhere else is refused', () {
    for (final path in [
      '',
      'clinics',
      'ampdent.db.sqlite',
      '../ampdent.db.sqlite',
      'clinics/../ampdent.db.sqlite',
      'clinics/c1/patients/p1/images/../../../../../ampdent.db.sqlite',
      r'clinics\..\ampdent.db.sqlite',
      'clinics//ampdent.db.sqlite',
      'licences/.hidden',
      '/etc/passwd',
      '/sdcard/clinics/../../secret.jpg',
      'diagnostics/error-reports.json',
    ]) {
      expect(storeRelativePath(path), isNull, reason: path);
    }
  });

  test('objects are named under the clinic, then the patient', () {
    String name(String path) => clinicObjectName(path, clinicId: 'c1');
    expect(name('clinics/c1/patients/p1/images/i1.jpg'), 'c1/p1/images/i1.jpg');
    expect(
      name('clinics/c1/patients/p1/signatures/s1.png'),
      'c1/p1/signatures/s1.png',
    );
    expect(name('licences/l1-1.jpg'), 'c1/licences/l1-1.jpg');
    expect(name('signatures/s1.png'), 'c1/signatures/s1.png');
  });

  test('the content type comes from the bytes', () {
    expect(imageContentType([0xFF, 0xD8, 0xFF, 0]), 'image/jpeg');
    expect(imageContentType([0x89, 0x50, 0x4E, 0x47, 0]), 'image/png');
    expect(imageContentType([]), isNull);
    expect(imageContentType('SQLite format 3'.codeUnits), isNull);
  });
}
