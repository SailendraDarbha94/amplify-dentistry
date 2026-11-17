/// Photos and scans are stored without their metadata
/// (`lib/core/image_metadata.dart`; README.md, "Where data lives"). The
/// filter runs on real images (`test/helpers/image_fixtures.dart`) and the
/// engine decodes what it returns, to show the picture survives and still
/// stands the right way up. A source scan keeps the APIs that keep metadata
/// out of the app.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ampdent_mobile/core/image_metadata.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/dart_sources.dart';
import '../helpers/image_fixtures.dart';

/// Width and height of [bytes] as the engine shows them, EXIF orientation
/// applied.
Future<(int, int)> _shownSize(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final size = (frame.image.width, frame.image.height);
  frame.image.dispose();
  codec.dispose();
  return size;
}

/// The ancillary chunks that say how to show a PNG.
List<Uint8List> _display() => [
  pngChunk('sRGB', [0]),
  pngChunk('gAMA', [0, 0, 0xB1, 0x8F]),
  pngChunk('pHYs', [0, 0, 0x0B, 0x13, 0, 0, 0x0B, 0x13, 1]),
];

/// [barePng] as an editor or gallery app leaves it: the [_display] chunks
/// with text, XMP, EXIF, a timestamp and a private chunk between them.
Uint8List _editedPng() {
  final display = _display();
  return pngWith(barePng, [
    display[0],
    pngChunk('tEXt', latin1.encode('Comment\x00Asha Rao')),
    pngChunk(
      'iTXt',
      latin1.encode(
        'XML:com.adobe.xmp\x00\x00\x00\x00\x00'
        '<x:xmpmeta exif:GPSLatitude="17,23.4567N"/>',
      ),
    ),
    // The TIFF block of the camera's EXIF, as an eXIf chunk holds it.
    pngChunk('eXIf', cameraExifSegment().sublist(10)),
    pngChunk('tIME', [0x07, 0xEA, 11, 17, 10, 30, 0]),
    display[1],
    pngChunk('iDOT', List.filled(28, 0)),
    display[2],
  ]);
}

void main() {
  group('a JPEG', () {
    test('with nothing to remove comes back byte for byte', () {
      expect(withoutImageMetadata(bareJpeg), bareJpeg);
    });

    test('from a phone camera keeps only its picture and orientation', () {
      final clean = withoutImageMetadata(cameraJpeg())!;

      expect(clean, [
        ...bareJpeg.sublist(0, 2),
        ...orientationOnlyExif(6),
        ...bareJpeg.sublist(2),
      ]);
      for (final text in [
        'Samsung',
        'SM-A546E',
        '2026:11:17',
        'GPSLatitude',
        'Photoshop',
        'Asha Rao',
        'MPF',
        'MotionPhoto',
      ]) {
        expect(
          containsBytes(clean, latin1.encode(text)),
          isFalse,
          reason: text,
        );
      }
    });

    test('reads the orientation in either byte order', () {
      for (final endian in [Endian.little, Endian.big]) {
        for (var orientation = 2; orientation <= 8; orientation++) {
          final shot = cameraJpeg(orientation: orientation, endian: endian);
          expect(
            withoutImageMetadata(shot)!.sublist(2, 38),
            orientationOnlyExif(orientation),
            reason: '$endian, orientation $orientation',
          );
        }
      }
    });

    test('shot upright keeps no EXIF at all', () {
      expect(withoutImageMetadata(cameraJpeg(orientation: 1)), bareJpeg);
    });

    test('keeps JFIF first, then the orientation, an ICC profile and the '
        'Adobe colour transform', () {
      final edited = jpegWith(bareJpeg, [
        jfifSegment(),
        cameraExifSegment(orientation: 3),
        iccSegment(),
        mpfSegment(),
        adobeSegment(),
      ]);

      expect(withoutImageMetadata(edited), [
        ...bareJpeg.sublist(0, 2),
        ...jfifSegment(),
        ...orientationOnlyExif(3),
        ...iccSegment(),
        ...adobeSegment(),
        ...bareJpeg.sublist(2),
      ]);
    });

    test('passes scan data through: stuffed bytes, restarts, later scans', () {
      // Two scans as a progressive JPEG has them, a comment and a fill byte
      // between them, and a trailer after the end.
      final sos = jpegSegment(0xDA, [1, 1, 0, 0, 63, 0]);
      final dht = jpegSegment(0xC4, [0, ...List.filled(16, 0)]);
      final firstScan = [0x12, 0xFF, 0x00, 0x34, 0xFF, 0xD0, 0x56];
      final secondScan = [0x78, 0xFF, 0xD7, 0x9A];
      final file = Uint8List.fromList([
        0xFF, 0xD8, //
        ...sos, ...firstScan,
        ...commentSegment(),
        ...dht,
        0xFF, ...sos, ...secondScan,
        0xFF, 0xD9, //
        ...motionPhotoTrailer,
      ]);

      expect(withoutImageMetadata(file), [
        0xFF, 0xD8, //
        ...sos, ...firstScan,
        ...dht,
        ...sos, ...secondScan,
        0xFF, 0xD9, //
      ]);
    });

    test('cut short still ends with an end-of-image marker', () {
      final cut = bareJpeg.sublist(0, bareJpeg.length - 2);
      expect(withoutImageMetadata(cut), bareJpeg);
    });

    test('that the filter cannot follow is refused', () {
      // A segment longer than the file, no scan at all, and junk where a
      // marker belongs.
      final tooLong = [0xFF, 0xD8, 0xFF, 0xE1, 0xFF, 0xFF, 1, 2];
      final noScan = [0xFF, 0xD8, ...commentSegment(), 0xFF, 0xD9];
      final junk = [0xFF, 0xD8, 0xFF, 0xE1, 0, 4, 1, 2, 0x12, 0xFF, 0xD9];
      for (final bytes in [tooLong, noScan, junk]) {
        expect(withoutImageMetadata(Uint8List.fromList(bytes)), isNull);
      }
    });
  });

  group('a PNG', () {
    test('with nothing to remove comes back byte for byte', () {
      expect(withoutImageMetadata(barePng), barePng);
    });

    test('loses its text, XMP, EXIF, time and unknown chunks and keeps the '
        'ones that say how to show it', () {
      expect(withoutImageMetadata(_editedPng()), pngWith(barePng, _display()));
    });

    test('cut short keeps what it has and gets its IEND back', () {
      final noEnd = barePng.sublist(0, barePng.length - 12);
      final halfEnd = barePng.sublist(0, barePng.length - 2);
      expect(withoutImageMetadata(noEnd), barePng);
      expect(withoutImageMetadata(halfEnd), barePng);
    });

    test('without image data is refused', () {
      const ihdrEnd = 8 + 12 + 13;
      final noImage = [
        ...barePng.sublist(0, ihdrEnd),
        ...pngChunk('tEXt', latin1.encode('Comment\x00Asha Rao')),
        ...barePng.sublist(barePng.length - 12),
      ];
      expect(withoutImageMetadata(Uint8List.fromList(noImage)), isNull);
    });
  });

  test('every other format is refused', () {
    expect(withoutImageMetadata(heicHeader), isNull);
    expect(
      withoutImageMetadata(latin1.encode('GIF89a\x10\x00\x08\x00')),
      isNull,
    );
    expect(withoutImageMetadata(Uint8List(0)), isNull);
  });

  group('what the filter returns, decoded by the engine', () {
    test('is the same picture, still the right way up', () async {
      expect(await _shownSize(bareJpeg), (16, 8));
      // Orientation 6: turned a quarter clockwise to show, 8 wide, 16 high.
      expect(await _shownSize(cameraJpeg()), (
        8,
        16,
      ), reason: 'the engine applies the EXIF orientation');
      expect(await _shownSize(withoutImageMetadata(cameraJpeg())!), (8, 16));
      expect(
        await _shownSize(withoutImageMetadata(cameraJpeg(orientation: 1))!),
        (16, 8),
      );
    });

    test('is a PNG that still decodes', () async {
      expect(await _shownSize(withoutImageMetadata(_editedPng())!), (16, 8));
    });
  });

  group('writeWithoutMetadata', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('ampdent-metadata-');
    });
    tearDown(() => dir.delete(recursive: true));

    test('writes the picture without its metadata', () async {
      final file = await writeWithoutMetadata(
        cameraJpeg(),
        '${dir.path}/a.jpg',
      );
      expect(file.readAsBytesSync(), withoutImageMetadata(cameraJpeg()));
    });

    test('refuses any other format and writes nothing', () async {
      await expectLater(
        writeWithoutMetadata(heicHeader, '${dir.path}/b.jpg'),
        throwsFormatException,
      );
      expect(dir.listSync(), isEmpty);
    });

    test('copyWithoutMetadata stores a file the same way', () async {
      final source = File('${dir.path}/IMG_0001.PNG')
        ..writeAsBytesSync(_editedPng());
      final copy = await copyWithoutMetadata(source, '${dir.path}/copy.png');
      expect(copy.readAsBytesSync(), withoutImageMetadata(_editedPng()));
    });
  });

  group('the app', () {
    final app = dartSources(['lib']);
    final picking = RegExp(r'\.pick(Image|MultiImage|Media)\(');

    test('never asks the encoder to keep EXIF', () {
      expect(sourcesUsing(app, RegExp(r'keepExif:\s*true')), isEmpty);
      final encoding = sourcesUsing(app, 'compressAndGetFile(');
      expect(encoding, ['lib/features/notes/photos/photo_store.dart']);
      expect(app[encoding.single], matches(RegExp(r'keepExif:\s*false')));
    });

    test('never asks image_picker for full metadata', () {
      expect(
        sourcesUsing(app, RegExp(r'requestFullMetadata:\s*true')),
        isEmpty,
      );
      final pickers = sourcesUsing(app, picking);
      expect(pickers, isNotEmpty);
      for (final path in pickers) {
        expect(
          app[path],
          matches(RegExp(r'requestFullMetadata:\s*false')),
          reason: path,
        );
      }
    });

    test('stores photos and scans only through the encoder or the filter', () {
      // XFile.saveTo, File.copy and a plain write keep every byte, EXIF and
      // GPS included.
      expect(sourcesUsing(app, '.saveTo('), isEmpty);
      for (final path in [
        'lib/features/notes/photos/photo_store.dart',
        'lib/features/compliance/licence_document_store.dart',
      ]) {
        expect(app[path], isNot(contains('.copy(')), reason: path);
        expect(app[path], isNot(contains('writeAsBytes')), reason: path);
      }
    });
  });
}
