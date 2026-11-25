/// Photos and scans go into the store folder without what their files say
/// about where, when and with what they were taken: EXIF (GPS position,
/// capture time, camera make, model and serial number), XMP, IPTC, maker
/// notes, comments, embedded previews and data appended after the image.
///
/// Clinical photos are re-encoded by the platform encoder, which writes none
/// of it (`compressWithoutMetadata` in
/// `features/notes/photos/photo_store.dart`). This file is the pure-Dart
/// filter for what is stored without re-encoding: a photo the encoder could
/// not handle, and licence scans, which image_picker has already resized and
/// given the source's EXIF (GPS included) on the way. It keeps JPEG and PNG
/// images and refuses every other format. README.md, "Where data lives".
library;

import 'dart:io';
import 'dart:typed_data';

/// [bytes] without their metadata when they are a JPEG or PNG image; null
/// for any other format, or a file this filter cannot follow.
///
/// A JPEG keeps its frame, tables and scans, the JFIF header, an ICC colour
/// profile and Adobe's colour-transform segment. Of its EXIF it keeps only
/// the orientation, so the photo still shows the right way up. Everything
/// after the end-of-image marker goes: MPF previews, HDR gain maps and
/// motion-photo video.
///
/// A PNG keeps its image chunks and the ones that say how to show the
/// pixels; text chunks (where XMP and comments live), eXIf, tIME and any
/// chunk not known here go.
///
/// A file cut short, as decoders still show it, keeps what it has and gets
/// its end marker back (EOI, IEND).
Uint8List? withoutImageMetadata(Uint8List bytes) {
  if (bytes.length > 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == _soi &&
      bytes[2] == 0xFF) {
    return _jpegWithoutMetadata(bytes);
  }
  if (_startsWith(bytes, _pngSignature)) return _pngWithoutMetadata(bytes);
  return null;
}

/// Writes [bytes], a JPEG or PNG image, at [targetPath] without their
/// metadata ([withoutImageMetadata]) and returns the file. Anything else is
/// refused with a [FormatException] before a byte is written.
Future<File> writeWithoutMetadata(Uint8List bytes, String targetPath) async {
  final clean = withoutImageMetadata(bytes);
  if (clean == null) {
    throw const FormatException(
      'not a JPEG or PNG image that can be stored without its metadata',
    );
  }
  return File(targetPath).writeAsBytes(clean, flush: true);
}

/// [writeWithoutMetadata] for the contents of [source]; usable as a
/// `PhotoCompressor`.
Future<File> copyWithoutMetadata(File source, String targetPath) async =>
    writeWithoutMetadata(await source.readAsBytes(), targetPath);

// JPEG markers (ITU-T T.81, table B.1).
const int _soi = 0xD8;
const int _eoi = 0xD9;
const int _sos = 0xDA;
const int _rst0 = 0xD0;
const int _rst7 = 0xD7;
const int _tem = 0x01;
const int _app0 = 0xE0;
const int _app1 = 0xE1;

Uint8List? _jpegWithoutMetadata(Uint8List b) {
  final parts = <Uint8List>[];
  int? orientation;
  var scanned = false;
  var pos = 2;
  while (pos < b.length) {
    // A marker: 0xFF, any number of 0xFF fill bytes, then its code.
    if (b[pos] != 0xFF) return null;
    while (pos < b.length && b[pos] == 0xFF) {
      pos++;
    }
    if (pos >= b.length) break;
    final marker = b[pos++];
    if (marker == _eoi) break;
    if (marker == 0x00 || marker == _soi) return null;
    if (marker == _tem || (marker >= _rst0 && marker <= _rst7)) {
      parts.add(Uint8List.fromList([0xFF, marker]));
      continue;
    }
    if (pos + 2 > b.length) return null;
    final end = pos + (b[pos] << 8 | b[pos + 1]);
    if (end < pos + 2 || end > b.length) return null;
    final payload = Uint8List.sublistView(b, pos + 2, end);
    if (marker == _app1 && _hasId(payload, 'Exif\x00\x00')) {
      orientation ??= _exifOrientation(payload);
    }
    if (_isImageSegment(marker, payload)) {
      parts.add(Uint8List.sublistView(b, pos - 2, end));
    }
    pos = end;
    if (marker == _sos) {
      scanned = true;
      final start = pos;
      pos = _endOfScan(b, pos);
      parts.add(Uint8List.sublistView(b, start, pos));
    }
  }
  if (!scanned) return null;

  final out = BytesBuilder(copy: false)..add(const [0xFF, _soi]);
  var rest = 0;
  // JFIF asks to come first; the orientation follows it.
  if (parts.first[1] == _app0) {
    out.add(parts.first);
    rest = 1;
  }
  if (orientation != null && orientation != 1) {
    out.add(_orientationSegment(orientation));
  }
  for (final part in parts.skip(rest)) {
    out.add(part);
  }
  out.add(const [0xFF, _eoi]);
  return out.takeBytes();
}

/// Whether a JPEG segment is part of the picture rather than metadata:
/// everything but the application segments (APP0 to APP15) and comments,
/// except the JFIF header, an ICC colour profile and Adobe's colour
/// transform, which decoders need.
bool _isImageSegment(int marker, Uint8List payload) => switch (marker) {
  _app0 => _hasId(payload, 'JFIF\x00'),
  0xE2 => _hasId(payload, 'ICC_PROFILE\x00'),
  0xEE => _hasId(payload, 'Adobe'),
  (>= _app1 && <= 0xEF) || 0xFE => false,
  _ => true,
};

/// Where the entropy-coded data that starts at [pos] ends: at the first 0xFF
/// that is not a stuffed zero byte or a restart marker.
int _endOfScan(Uint8List b, int pos) {
  var at = pos;
  while (at + 1 < b.length) {
    if (b[at] != 0xFF) {
      at++;
      continue;
    }
    final next = b[at + 1];
    if (next != 0x00 && (next < _rst0 || next > _rst7)) return at;
    at += 2;
  }
  return b.length;
}

/// The orientation (1 to 8) in IFD0 of an EXIF APP1 [payload], or null.
int? _exifOrientation(Uint8List payload) {
  const header = 6; // Exif\0\0
  if (payload.length < header + 8) return null;
  final tiff = ByteData.sublistView(payload, header);
  final Endian endian;
  switch (tiff.getUint16(0)) {
    case 0x4949: // II
      endian = Endian.little;
    case 0x4D4D: // MM
      endian = Endian.big;
    default:
      return null;
  }
  if (tiff.getUint16(2, endian) != 42) return null;
  final ifd = tiff.getUint32(4, endian);
  if (ifd < 8 || ifd + 2 > tiff.lengthInBytes) return null;
  final count = tiff.getUint16(ifd, endian);
  for (var i = 0; i < count; i++) {
    final entry = ifd + 2 + i * 12;
    if (entry + 12 > tiff.lengthInBytes) return null;
    if (tiff.getUint16(entry, endian) != 0x0112) continue;
    // One SHORT, held in the first two bytes of the value field.
    if (tiff.getUint16(entry + 2, endian) != 3 ||
        tiff.getUint32(entry + 4, endian) != 1) {
      return null;
    }
    final value = tiff.getUint16(entry + 8, endian);
    return value >= 1 && value <= 8 ? value : null;
  }
  return null;
}

/// An EXIF APP1 segment that holds nothing but [orientation]: a big-endian
/// TIFF header and an IFD0 with that one entry.
Uint8List _orientationSegment(int orientation) {
  final segment = ByteData(36)
    ..setUint16(0, 0xFF00 | _app1)
    ..setUint16(2, 34) // the length counts itself, not the marker
    ..setUint32(4, 0x45786966) // Exif, then two zero bytes
    ..setUint16(10, 0x4D4D) // MM: big-endian
    ..setUint16(12, 42)
    ..setUint32(14, 8) // IFD0 right after the header
    ..setUint16(18, 1) // one entry
    ..setUint16(20, 0x0112) // Orientation
    ..setUint16(22, 3) // SHORT
    ..setUint32(24, 1) // one value
    ..setUint16(28, orientation);
  // The value's padding and the "no next IFD" offset stay zero.
  return segment.buffer.asUint8List();
}

const List<int> _pngSignature = [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
];

/// The ancillary PNG chunks that say how to show the pixels: transparency,
/// colour space and profile, gamma, HDR levels, significant bits,
/// background, histogram, physical size, suggested palettes and APNG
/// animation.
const Set<String> _pngDisplayChunks = {
  'tRNS',
  'cHRM',
  'gAMA',
  'iCCP',
  'sBIT',
  'sRGB',
  'cICP',
  'mDCV',
  'cLLI',
  'bKGD',
  'hIST',
  'pHYs',
  'sPLT',
  'acTL',
  'fcTL',
  'fdAT',
};

/// The IEND chunk: no data, then its CRC.
const List<int> _pngEnd = [
  0,
  0,
  0,
  0,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

Uint8List? _pngWithoutMetadata(Uint8List b) {
  final view = ByteData.sublistView(b);
  final out = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(b, 0, _pngSignature.length));
  var pos = _pngSignature.length;
  var hasImage = false;
  // Up to IEND, or to a chunk cut short: decoders show such a file, so it
  // is kept and given its IEND back.
  while (pos + 12 <= b.length) {
    final end = pos + 12 + view.getUint32(pos);
    if (end > b.length) break;
    final type = String.fromCharCodes(b, pos + 4, pos + 8);
    if (type == 'IEND') break;
    hasImage = hasImage || type == 'IDAT';
    // A critical chunk (upper-case first letter) is the image itself.
    if ((b[pos + 4] & 0x20) == 0 || _pngDisplayChunks.contains(type)) {
      out.add(Uint8List.sublistView(b, pos, end));
    }
    pos = end;
  }
  if (!hasImage) return null;
  out.add(_pngEnd);
  return out.takeBytes();
}

bool _startsWith(Uint8List bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}

/// Whether a segment [payload] starts with the identifier [id].
bool _hasId(Uint8List payload, String id) => _startsWith(payload, id.codeUnits);
