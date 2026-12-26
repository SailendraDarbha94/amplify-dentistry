/// Fixtures of the file-copy tests: tiny files that look like a JPEG or a
/// PNG, a storage held in memory, and rows that point to files.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/clinic_files/remote_file_store.dart';

import '../helpers/test_env.dart';

/// Bytes with a JPEG's first bytes, [size] long, different per [seed].
Uint8List jpeg(int seed, {int size = 64}) =>
    Uint8List.fromList([0xFF, 0xD8, 0xFF, ...List.filled(size - 3, seed)]);

/// Bytes with a PNG's first bytes.
Uint8List png(int seed) =>
    Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, ...List.filled(20, seed)]);

/// Writes [bytes] at [relative] under [root].
File writeFile(Directory root, String relative, List<int> bytes) =>
    File('${root.path}/$relative')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);

/// A clinic's file storage in memory.
class MemoryFileStore implements RemoteFileStore {
  /// Files by object name.
  final Map<String, Uint8List> files = {};

  /// Names put, in order, failed ones included.
  final List<String> puts = [];

  /// Names asked for.
  final List<String> gets = [];

  /// Failure for a name, or null to let it through.
  FileTransferFailure? Function(String name)? failWhere;

  @override
  Future<void> put(
    String name,
    Uint8List bytes, {
    required String contentType,
  }) async {
    puts.add(name);
    final failure = failWhere?.call(name);
    if (failure != null) throw FileTransferException(failure, 'test');
    files.putIfAbsent(name, () => bytes);
  }

  @override
  Future<Uint8List?> get(String name) async {
    gets.add(name);
    final failure = failWhere?.call(name);
    if (failure != null) throw FileTransferException(failure, 'test');
    return files[name];
  }
}

final DateTime _t = DateTime.utc(2026, 11, 2, 9);

/// A photo row for [path].
ImageRecord photoRow(
  String id,
  String path, {
  String? sha256,
  ImageKind kind = ImageKind.photoIntraoral,
}) => ImageRecord(
  id: id,
  clinicId: testClinicId,
  patientId: testPatientId,
  kind: kind,
  filePath: path,
  capturedAt: _t,
  sha256: sha256,
  createdAt: _t,
);

/// A signed consent row whose signature is at [path].
ConsentRecord consentRow(String id, String path) => ConsentRecord(
  id: id,
  clinicId: testClinicId,
  patientId: testPatientId,
  templateCode: 'RCT',
  templateVersionHash: 'v1',
  languageCode: 'en',
  renderedText: 'I consent.',
  signerName: 'Asha',
  signerRelation: SignerRelation.self,
  signatureImagePath: path,
  signedAt: _t,
  dentistId: testDentistId,
  dentistRegistrationNumber: 'A-1',
  deviceId: testDeviceId,
  documentHash: 'hash',
  createdAt: _t,
);

/// A licence row whose scan is at [path].
Licence licenceRow(String id, String path) => Licence(
  id: id,
  clinicId: testClinicId,
  kind: LicenceKind.aerbRegistration,
  identifier: 'AERB-1',
  documentPath: path,
  createdAt: _t,
  updatedAt: _t,
);
