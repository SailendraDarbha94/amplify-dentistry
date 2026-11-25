/// Image files for the tests of how photos and scans are stored
/// (`lib/core/image_metadata.dart`): a real JPEG and PNG with no metadata,
/// and the segments and chunks phones and editors add to them.
library;

import 'dart:convert';
import 'dart:typed_data';

/// A 16x8 baseline JPEG (left half red, right half blue) holding only what
/// a decoder needs: SOI, quantisation and Huffman tables, the frame, a
/// restart interval, one scan and EOI. Made with macOS `sips`, which also
/// wrote EXIF and Photoshop segments; those were cut out.
final Uint8List bareJpeg = base64Decode(
  '/9j/wAARCAAIABADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL'
  '/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAk'
  'M2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4'
  'eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ'
  '2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL'
  '/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAV'
  'YnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3'
  'eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX'
  '2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9sAQwAJCQkJCQkQCQkQFhAQEBYeFhYWFh4mHh4eHh4m'
  'LiYmJiYmJi4uLi4uLi4uNzc3Nzc3QEBAQEBISEhISEhISEhI/9sAQwELDAwSERIfEREfSzMq'
  'M0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tLS0tL/90A'
  'BAAB/9oADAMBAAIRAxEAPwDnKxK26xK9Ph//AJefL9T2M8/5d/P9D//Z',
);

/// A 16x8 RGB PNG with only IHDR, IDAT and IEND.
final Uint8List barePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABAAAAAICAIAAAB/FOjAAAAAFklEQVR42mM4oaGBFeEQPsEw'
  'qoEWGgA3zYwBna7LSQAAAABJRU5ErkJggg==',
);

/// The start of a HEIC file: an image format the store does not take.
final Uint8List heicHeader = Uint8List.fromList([
  ...[0, 0, 0, 24],
  ...latin1.encode('ftypheic'),
  ...[0, 0, 0, 0],
  ...latin1.encode('mif1heic'),
]);

/// A JPEG segment: marker, length, payload.
Uint8List jpegSegment(int marker, List<int> payload) => Uint8List.fromList([
  0xFF,
  marker,
  (payload.length + 2) >> 8,
  (payload.length + 2) & 0xFF,
  ...payload,
]);

/// [jpeg] with [segments] inserted right after its SOI and [trailer]
/// appended after its EOI.
Uint8List jpegWith(
  Uint8List jpeg,
  List<List<int>> segments, {
  List<int> trailer = const [],
}) => Uint8List.fromList([
  ...jpeg.sublist(0, 2),
  for (final segment in segments) ...segment,
  ...jpeg.sublist(2),
  ...trailer,
]);

/// The EXIF APP1 segment of a phone camera shot, in [endian] byte order:
/// IFD0 with make, model, [orientation] and pointers to an EXIF IFD that
/// holds the capture time and a GPS IFD that holds a position.
Uint8List cameraExifSegment({
  int orientation = 6,
  Endian endian = Endian.little,
}) {
  const asciiType = 2, shortType = 3, longType = 4, rationalType = 5;
  final tiff = ByteData(232);
  var at = 0;
  void u16(int v) {
    tiff.setUint16(at, v, endian);
    at += 2;
  }

  void u32(int v) {
    tiff.setUint32(at, v, endian);
    at += 4;
  }

  void bytes(List<int> values) {
    for (final v in values) {
      tiff.setUint8(at++, v);
    }
  }

  void entry(int tag, int type, int count, int valueOrOffset) {
    u16(tag);
    u16(type);
    u32(count);
    u32(valueOrOffset);
  }

  void text(String s) => bytes([...latin1.encode(s), 0]);

  bytes(latin1.encode(endian == Endian.little ? 'II' : 'MM'));
  u16(42);
  u32(8);
  // IFD0 at 8; its strings follow at 74 and 82.
  u16(5);
  entry(0x010F, asciiType, 8, 74); // Make
  entry(0x0110, asciiType, 9, 82); // Model
  u16(0x0112); // Orientation: one SHORT, held in the value field
  u16(shortType);
  u32(1);
  u16(orientation);
  u16(0);
  entry(0x8769, longType, 1, 92); // EXIF IFD
  entry(0x8825, longType, 1, 130); // GPS IFD
  u32(0);
  text('Samsung');
  text('SM-A546E');
  bytes([0]);
  // EXIF IFD at 92; the capture time follows at 110.
  u16(1);
  entry(0x9003, asciiType, 20, 110); // DateTimeOriginal
  u32(0);
  text('2026:11:17 10:30:00');
  // GPS IFD at 130; latitude and longitude follow at 184 and 208.
  u16(4);
  u16(0x0001); // GPSLatitudeRef 'N', held in the value field
  u16(asciiType);
  u32(2);
  bytes([0x4E, 0, 0, 0]);
  entry(0x0002, rationalType, 3, 184); // GPSLatitude
  u16(0x0003); // GPSLongitudeRef 'E'
  u16(asciiType);
  u32(2);
  bytes([0x45, 0, 0, 0]);
  entry(0x0004, rationalType, 3, 208); // GPSLongitude
  u32(0);
  for (final value in [17, 1, 23, 1, 4567, 100, 78, 1, 28, 1, 1234, 100]) {
    u32(value);
  }
  assert(at == tiff.lengthInBytes, 'TIFF layout is $at bytes');
  return jpegSegment(0xE1, [
    ...latin1.encode('Exif\x00\x00'),
    ...tiff.buffer.asUint8List(),
  ]);
}

/// The EXIF APP1 segment the store writes for [orientation]: a big-endian
/// TIFF header and an IFD0 holding only that.
Uint8List orientationOnlyExif(int orientation) => jpegSegment(0xE1, [
  ...latin1.encode('Exif\x00\x00'),
  ...latin1.encode('MM'),
  ...[0, 42, 0, 0, 0, 8],
  ...[0, 1],
  ...[0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0],
  ...[0, 0, 0, 0],
]);

/// XMP as photo editors and gallery apps write it, with a position.
Uint8List xmpSegment() => jpegSegment(
  0xE1,
  latin1.encode(
    'http://ns.adobe.com/xap/1.0/\x00<x:xmpmeta xmlns:x="adobe:ns:meta/">'
    '<rdf:RDF><rdf:Description exif:GPSLatitude="17,23.4567N" '
    'exif:GPSLongitude="78,28.1234E"/></rdf:RDF></x:xmpmeta>',
  ),
);

/// A Multi-Picture Format index, which points at images after the EOI
/// (HDR gain maps, depth maps, previews).
Uint8List mpfSegment() =>
    jpegSegment(0xE2, [...latin1.encode('MPF\x00'), ...latin1.encode('MM')]);

/// Photoshop's IPTC block with a caption.
Uint8List iptcSegment() => jpegSegment(
  0xED,
  latin1.encode('Photoshop 3.0\x008BIM\x04\x04Smile Dental, Hyderabad'),
);

/// A comment naming the patient.
Uint8List commentSegment() => jpegSegment(0xFE, latin1.encode('Asha Rao'));

/// A JFIF header.
Uint8List jfifSegment() => jpegSegment(0xE0, [
  ...latin1.encode('JFIF\x00'),
  ...[1, 1, 0, 0, 1, 0, 1, 0, 0],
]);

/// An ICC colour profile segment around a stand-in profile.
Uint8List iccSegment() => jpegSegment(0xE2, [
  ...latin1.encode('ICC_PROFILE\x00'),
  ...[1, 1],
  ...latin1.encode('stand-in profile'),
]);

/// Adobe's colour-transform segment.
Uint8List adobeSegment() => jpegSegment(0xEE, [
  ...latin1.encode('Adobe'),
  ...[0, 100, 0, 0, 0, 0, 1],
]);

/// What a motion photo appends after the EOI.
final Uint8List motionPhotoTrailer = Uint8List.fromList([
  ...latin1.encode('MotionPhoto_Data'),
  ...[0, 0, 0, 24],
  ...latin1.encode('ftypmp42'),
]);

/// A phone camera shot with everything phones and gallery apps add: EXIF
/// with position, capture time and camera, XMP, an MPF index, an IPTC
/// caption, a comment and a motion-photo trailer.
Uint8List cameraJpeg({int orientation = 6, Endian endian = Endian.little}) =>
    jpegWith(bareJpeg, [
      cameraExifSegment(orientation: orientation, endian: endian),
      xmpSegment(),
      mpfSegment(),
      iptcSegment(),
      commentSegment(),
    ], trailer: motionPhotoTrailer);

/// A PNG chunk with its CRC.
Uint8List pngChunk(String type, List<int> data) {
  final body = [...latin1.encode(type), ...data];
  final chunk = ByteData(12 + data.length)..setUint32(0, data.length);
  for (var i = 0; i < body.length; i++) {
    chunk.setUint8(4 + i, body[i]);
  }
  chunk.setUint32(8 + data.length, _crc32(body));
  return chunk.buffer.asUint8List();
}

/// [png] with [chunks] inserted right after its IHDR chunk.
Uint8List pngWith(Uint8List png, List<List<int>> chunks) {
  const ihdrEnd = 8 + 12 + 13;
  return Uint8List.fromList([
    ...png.sublist(0, ihdrEnd),
    for (final chunk in chunks) ...chunk,
    ...png.sublist(ihdrEnd),
  ]);
}

int _crc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc ^= b;
    for (var k = 0; k < 8; k++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}

/// Whether [needle] occurs in [haystack].
bool containsBytes(List<int> haystack, List<int> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < needle.length && match; j++) {
      match = haystack[i + j] == needle[j];
    }
    if (match) return true;
  }
  return false;
}
