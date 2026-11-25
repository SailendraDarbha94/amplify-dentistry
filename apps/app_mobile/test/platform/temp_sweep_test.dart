/// The launch sweep of temporary copies (`lib/core/temp_sweep.dart`), over
/// scratch directories standing in for Android's `cache/`, iOS's `tmp/` and
/// the store folder.
///
/// Directories cannot be back-dated from Dart, so the sweep runs on a clock
/// an hour ahead: everything created by the test is old, and a file dated
/// five minutes before that clock is "young".
library;

import 'dart:io';

import 'package:ampdent_mobile/core/temp_files.dart';
import 'package:ampdent_mobile/core/temp_sweep.dart';
import 'package:flutter_test/flutter_test.dart';

const String _uuid = '3f2c8a10-5b7e-4c1d-9a6f-0e4b2d8c7a91';
const String _uuid2 = 'B1E2C3D4-0A1B-4C2D-8E3F-1234567890AB';
const String _uuid3 = '9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a';

void main() {
  late Directory scratch;
  late Directory cache;
  late Directory tmp;
  late Directory store;
  final later = DateTime.now().add(const Duration(hours: 1));
  final young = later.subtract(const Duration(minutes: 5));

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('ampdent-sweep-');
    cache = Directory('${scratch.path}/cache')..createSync();
    tmp = Directory('${scratch.path}/tmp')..createSync();
    store = Directory('${scratch.path}/support/ampdent')
      ..createSync(recursive: true);
  });
  tearDown(() => scratch.delete(recursive: true));

  File write(Directory root, String relative, {DateTime? modified}) {
    final file = File('${root.path}/$relative')
      ..createSync(recursive: true)
      ..writeAsStringSync(relative);
    if (modified != null) file.setLastModifiedSync(modified);
    return file;
  }

  bool has(Directory root, String relative) =>
      FileSystemEntity.typeSync('${root.path}/$relative', followLinks: false) !=
      FileSystemEntityType.notFound;

  Future<TemporarySweepReport> sweep({List<Directory>? roots}) =>
      sweepTemporaryCopies(
        roots: roots ?? [cache, tmp],
        protect: [store],
        clock: () => later,
      );

  test('deletes every kind of copy the app and its plugins leave', () async {
    final copies = {
      cache: [
        '$shareStagingFolder/$_uuid/Record_P-0001_2026-11-16.pdf',
        '$shareStagingFolder/$_uuid2/audit-2026-11-01-2026-11-16.csv',
        'export-P-0001-20261101-1030/record.pdf',
        'export-P-0001-20261101-1030/record.json',
        'clinic-export-20261101-1030/clinic-Smile-20261101-1030.json',
        '$_uuid/audit-2026-11-01-2026-11-16.csv',
        '$_uuid2/IMG_20261101_103000.jpg',
        '${_uuid}1234567890.jpg',
        '$_uuid-42.jpg',
        'scaled_IMG_20261101_103000.jpg',
        'share_plus/Record_P-0001_2026-11-16.pdf',
        'share_plus/$_uuid.jpg',
        'share/Rx_ABC123.pdf',
        'printing123456.tmp',
        'printing-98765pdf',
      ],
      tmp: [
        'image_picker_6F9619FF-8B86-D011-B42D-00CF4FC964FF-1234-0000.jpg',
        'LabSlip_Crown_P-0001.pdf',
      ],
    };
    copies.forEach((root, names) {
      for (final name in names) {
        write(root, name);
      }
    });
    // flutter_image_compress's scratch file has no extension at all.
    write(cache, _uuid3);

    final report = await sweep();

    expect(cache.listSync(), isEmpty);
    expect(tmp.listSync(), isEmpty);
    expect(report.failed, 0);
    expect(report.waiting, 0);
    expect(report.deleted, greaterThanOrEqualTo(15));
  });

  test('leaves every other name alone', () async {
    const others = [
      'flutter_engine/shader.bin',
      'WebView/Default/Cache/data_0',
      'notes.txt',
      'export/record.pdf',
      'export-unfinished/record.pdf',
      '$_uuid.png',
      'image.jpg',
      'shared/x.pdf',
      'printing.tmp',
    ];
    for (final name in others) {
      write(cache, name);
    }
    write(tmp, 'sqlite/etilqs_abc');
    write(tmp, 'IMG_0001.HEIC');

    final report = await sweep();

    for (final name in others) {
      expect(has(cache, name), isTrue, reason: name);
    }
    expect(has(tmp, 'sqlite/etilqs_abc'), isTrue);
    expect(has(tmp, 'IMG_0001.HEIC'), isTrue);
    expect(report.deleted, 0);
  });

  test('keeps a copy changed within the grace period for a later launch', () {
    write(cache, 'share_plus/just-shared.pdf', modified: young);
    write(cache, 'share_plus/shared-earlier.pdf');
    write(cache, '$shareStagingFolder/$_uuid/Record.pdf', modified: young);
    write(cache, '$_uuid2/IMG_1.jpg', modified: young);
    write(tmp, 'image_picker_ABC.jpg', modified: young);

    return sweep().then((report) {
      expect(has(cache, 'share_plus/just-shared.pdf'), isTrue);
      expect(has(cache, 'share_plus/shared-earlier.pdf'), isFalse);
      expect(has(cache, '$shareStagingFolder/$_uuid/Record.pdf'), isTrue);
      expect(has(cache, '$_uuid2/IMG_1.jpg'), isTrue, reason: 'newest wins');
      expect(has(tmp, 'image_picker_ABC.jpg'), isTrue);
      expect(report.waiting, 4);
      expect(report.deleted, 1);
    });
  });

  test('an emptied holder folder goes, a holder still in use stays', () async {
    write(cache, 'share_plus/old.pdf');
    write(cache, 'share/old.pdf');
    write(cache, 'share/new.pdf', modified: young);

    await sweep();

    expect(has(cache, 'share_plus'), isFalse);
    expect(has(cache, 'share'), isTrue);
    expect(has(cache, 'share/new.pdf'), isTrue);
  });

  test('never touches the store folder, wherever it sits', () async {
    write(store, 'ampdent.db.sqlite');
    write(store, 'clinics/c1/patients/p1/images/$_uuid.jpg');
    // A store folder inside a temporary root, under a name the sweep knows,
    // and a temporary root that is the store itself: both are left alone.
    final inCache = Directory('${cache.path}/$_uuid')..createSync();
    write(inCache, 'ampdent.db.sqlite');
    write(store, 'scaled_IMG_1.jpg');
    write(store, 'share_plus/x.pdf');

    final report = await sweepTemporaryCopies(
      roots: [cache, tmp, store],
      protect: [store, inCache],
      clock: () => later,
    );

    expect(has(store, 'ampdent.db.sqlite'), isTrue);
    expect(has(store, 'clinics/c1/patients/p1/images/$_uuid.jpg'), isTrue);
    expect(has(store, 'scaled_IMG_1.jpg'), isTrue);
    expect(has(store, 'share_plus/x.pdf'), isTrue);
    expect(has(inCache, 'ampdent.db.sqlite'), isTrue);
    expect(report.deleted, 0);
  });

  test('deletes links without following them', () async {
    final outside = write(scratch, 'outside/IMG_9.jpg');
    final photo = write(store, 'clinics/c1/patients/p1/images/i1.jpg');
    Link('${cache.path}/scaled_link.jpg').createSync(outside.path);
    Directory('${cache.path}/share_plus').createSync();
    Link('${cache.path}/share_plus/i1.jpg').createSync(photo.path);

    await sweep();

    expect(has(cache, 'scaled_link.jpg'), isFalse);
    expect(outside.existsSync(), isTrue);
    expect(photo.existsSync(), isTrue, reason: 'a link into the store');
  });

  test('a missing root is skipped', () async {
    final report = await sweep(roots: [Directory('${scratch.path}/nowhere')]);
    expect(report.deleted + report.waiting + report.failed, 0);
  });

  test('each rule names who writes it and matches only its own type', () {
    for (final rule in temporaryCopyRules) {
      expect(rule.writer, isNotEmpty);
      expect(() => RegExp(rule.pattern), returnsNormally);
    }
    final pdf = temporaryCopyRules.firstWhere(
      (r) => r.pattern.endsWith(r'\.pdf$'),
    );
    expect(pdf.matches('Rx_1.pdf', FileSystemEntityType.file), isTrue);
    expect(pdf.matches('Rx_1.pdf', FileSystemEntityType.directory), isFalse);
  });
}
