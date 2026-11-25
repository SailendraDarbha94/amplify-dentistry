import 'dart:io';

import 'package:ampdent_mobile/core/image_metadata.dart';
import 'package:ampdent_mobile/features/compliance/licence_document_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import '../../helpers/image_fixtures.dart';

void main() {
  late Directory root;
  late Directory source;
  final clock = DateTime.utc(2026, 10, 25, 9);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ampdent-licences');
    source = await Directory.systemTemp.createTemp('ampdent-picked');
  });
  tearDown(() async {
    for (final d in [root, source]) {
      if (d.existsSync()) await d.delete(recursive: true);
    }
  });

  test('stores the scan under a relative licences/ path', () async {
    final picked = File('${source.path}/IMG_0001.JPG');
    await picked.writeAsBytes(bareJpeg);
    final store = LicenceDocumentStore(
      baseDirectory: () async => root,
      clock: () => clock,
    );
    final path = await store.store(XFile(picked.path), licenceId: 'lic-1');
    expect(path, 'licences/lic-1-${clock.millisecondsSinceEpoch}.jpg');
    final resolved = await store.resolve(path);
    expect(resolved.path, '${root.path}/$path');
    expect(resolved.existsSync(), isTrue);
    expect(await resolved.readAsBytes(), bareJpeg);
  });

  test("stores the scan without the picker's EXIF and GPS", () async {
    // image_picker's resize copies the source's EXIF, position included.
    final picked = File('${source.path}/scaled_IMG_0001.jpg')
      ..writeAsBytesSync(cameraJpeg());
    final store = LicenceDocumentStore(
      baseDirectory: () async => root,
      clock: () => clock,
    );

    final path = await store.store(XFile(picked.path), licenceId: 'lic-4');

    expect(
      (await store.resolve(path)).readAsBytesSync(),
      withoutImageMetadata(cameraJpeg()),
    );
  });

  test(
    'refuses an image that is not a JPEG or PNG and stores nothing',
    () async {
      final picked = File('${source.path}/IMG_0001.HEIC')
        ..writeAsBytesSync(heicHeader);
      final store = LicenceDocumentStore(baseDirectory: () async => root);

      await expectLater(
        store.store(XFile(picked.path), licenceId: 'lic-5'),
        throwsFormatException,
      );
      expect(
        Directory('${root.path}/licences').listSync(),
        isEmpty,
        reason: 'nothing written',
      );
    },
  );

  test('a legacy absolute path is re-rooted after a container move', () async {
    final old = await Directory.systemTemp.createTemp('ampdent-old-container');
    final legacy = File('${old.path}/licences/lic-9-1.jpg');
    await legacy.create(recursive: true);
    await legacy.writeAsBytes([1, 2, 3]);
    await File('${root.path}/licences/lic-9-1.jpg').create(recursive: true);
    await old.delete(recursive: true);
    final store = LicenceDocumentStore(baseDirectory: () async => root);
    expect(
      (await store.resolve(legacy.path)).path,
      '${root.path}/licences/lic-9-1.jpg',
    );
  });

  test("pickAndStore keeps the scan and deletes the picker's copy", () async {
    final cache = Directory('${source.path}/cache');
    final folder = Directory(
      '${cache.path}/3f2c8a10-5b7e-4c1d-9a6f-0e4b2d8c7a91',
    )..createSync(recursive: true);
    final copy = File('${folder.path}/IMG_0001.JPG')
      ..writeAsBytesSync(bareJpeg);
    final store = LicenceDocumentStore(
      picker: _FakePicker(copy.path),
      baseDirectory: () async => root,
      tempRoots: () async => [cache],
      clock: () => clock,
    );

    final path = await store.pickAndStore(
      ImageSource.gallery,
      licenceId: 'lic-2',
    );

    expect(path, 'licences/lic-2-${clock.millisecondsSinceEpoch}.jpg');
    expect((await store.resolve(path!)).readAsBytesSync(), bareJpeg);
    expect(copy.existsSync(), isFalse);
    expect(folder.existsSync(), isFalse);
  });

  test("a refused pick throws and still deletes the picker's copy", () async {
    final cache = Directory('${source.path}/cache')..createSync();
    final copy = File('${cache.path}/image_picker_ABC.heic')
      ..writeAsBytesSync(heicHeader);
    final store = LicenceDocumentStore(
      picker: _FakePicker(copy.path),
      baseDirectory: () async => root,
      tempRoots: () async => [cache],
    );

    await expectLater(
      store.pickAndStore(ImageSource.gallery, licenceId: 'lic-6'),
      throwsFormatException,
    );
    expect(copy.existsSync(), isFalse);
  });

  test('a pick outside the temporary directories is never deleted', () async {
    final original = File('${source.path}/DCIM/IMG_0002.JPG')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bareJpeg);
    final store = LicenceDocumentStore(
      picker: _FakePicker(original.path),
      baseDirectory: () async => root,
      tempRoots: () async => [Directory('${source.path}/cache')],
      clock: () => clock,
    );

    final path = await store.pickAndStore(
      ImageSource.gallery,
      licenceId: 'lic-3',
    );

    expect((await store.resolve(path!)).existsSync(), isTrue);
    expect(original.existsSync(), isTrue);
  });
}

/// Hands back [path] as the pick (null: cancelled).
class _FakePicker extends ImagePicker {
  _FakePicker(this.path);

  final String? path;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async => path == null ? null : XFile(path!);
}
