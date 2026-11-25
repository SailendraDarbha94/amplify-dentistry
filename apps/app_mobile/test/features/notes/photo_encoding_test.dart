/// The store's encoding (`compressWithoutMetadata` in
/// `lib/features/notes/photos/photo_store.dart`): what it asks of the
/// platform encoder, and what happens when the encoder fails. A recording
/// fake stands in for the encoder, which needs a phone.
library;

import 'dart:io';

import 'package:ampdent_mobile/core/image_metadata.dart';
import 'package:ampdent_mobile/features/notes/photos/photo_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/image_fixtures.dart';

void main() {
  final platform = FlutterImageCompressPlatform.instance;
  late Directory tmp;
  late _RecordingEncoder encoder;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ampdent-photo-encoding-');
    FlutterImageCompressPlatform.instance = encoder = _RecordingEncoder();
  });
  tearDown(() async {
    FlutterImageCompressPlatform.instance = platform;
    await tmp.delete(recursive: true);
  });

  File shot() => File('${tmp.path}/shot.jpg')..writeAsBytesSync(cameraJpeg());

  test('asks the platform encoder for an upright JPEG without EXIF', () async {
    final out = await compressWithoutMetadata(shot(), '${tmp.path}/out.jpg');

    expect(encoder.calls, [
      {
        'keepExif': false,
        'autoCorrectionAngle': true,
        'format': CompressFormat.jpeg,
        'quality': 82,
        'minWidth': 2048,
        'minHeight': 2048,
      },
    ]);
    expect(out.path, '${tmp.path}/out.jpg');
  });

  test('when the encoder fails, the copy drops the metadata', () async {
    encoder.failWith = PlatformException(code: 'decode_failed');

    final out = await compressWithoutMetadata(shot(), '${tmp.path}/out.jpg');

    expect(out.readAsBytesSync(), withoutImageMetadata(cameraJpeg()));
  });

  test('an image neither can store is refused and leaves no file', () async {
    encoder.failWith = PlatformException(code: 'decode_failed');
    final heic = File('${tmp.path}/IMG_0001.HEIC')
      ..writeAsBytesSync(heicHeader);
    final defaults = LocalPhotoStore(
      root: () async => Directory('${tmp.path}/docs'),
    );

    await expectLater(
      defaults.save(heic, clinicId: 'c1', patientId: 'p1', imageId: 'img9'),
      throwsFormatException,
    );
    expect(
      Directory('${tmp.path}/docs/clinics/c1/patients/p1/images').listSync(),
      isEmpty,
      reason: "the encoder's empty target is deleted",
    );
  });
}

/// Stands in for the platform encoder: records what it is asked and copies
/// the file, or, as Android does when it cannot decode, leaves an empty
/// target behind and throws [failWith].
class _RecordingEncoder extends UnsupportedFlutterImageCompress {
  final List<Map<String, Object>> calls = [];

  Object? failWith;

  @override
  Future<XFile?> compressAndGetFile(
    String path,
    String targetPath, {
    int minWidth = 1920,
    int minHeight = 1080,
    int inSampleSize = 1,
    int quality = 95,
    int rotate = 0,
    bool autoCorrectionAngle = true,
    CompressFormat format = CompressFormat.jpeg,
    bool keepExif = false,
    int numberOfRetries = 5,
  }) async {
    calls.add({
      'keepExif': keepExif,
      'autoCorrectionAngle': autoCorrectionAngle,
      'format': format,
      'quality': quality,
      'minWidth': minWidth,
      'minHeight': minHeight,
    });
    final target = File(targetPath)..writeAsBytesSync(const []);
    if (failWith case final error?) throw error;
    target.writeAsBytesSync(File(path).readAsBytesSync());
    return XFile(targetPath);
  }
}
