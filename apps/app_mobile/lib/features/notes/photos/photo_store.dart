import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_documents/ampdent_documents.dart' show sha256Hex;
import 'package:ampdent_mobile/core/image_metadata.dart';
import 'package:ampdent_mobile/core/stored_file_path.dart';
import 'package:ampdent_mobile/core/temp_files.dart' show deleteQuietly;
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';

const Logger _log = Logger('photos');

/// Writes a copy of [source] at [targetPath] that carries none of its
/// metadata, and returns it.
typedef PhotoCompressor = Future<File> Function(File source, String targetPath);

/// Result of storing a photo file.
@immutable
class StoredPhoto {
  /// Creates the result.
  const StoredPhoto({
    required this.filePath,
    required this.sha256,
    required this.bytes,
  });

  /// Store-relative path (`clinics/<clinicId>/patients/<patientId>/images/<id>.jpg`).
  final String filePath;

  /// Hex SHA-256 of the stored bytes.
  final String sha256;

  /// Stored size in bytes.
  final int bytes;
}

/// File storage for clinical photos. Paths handed out are relative to the
/// store root so the record survives an app-container move.
abstract class PhotoStore {
  /// Stores [source] for a patient without its metadata; returns the
  /// relative path and hash.
  Future<StoredPhoto> save(
    File source, {
    required String clinicId,
    required String patientId,
    required String imageId,
  });

  /// Absolute file for a stored path.
  Future<File> resolve(String filePath);
}

/// The store's encoding: [source] re-encoded as a JPEG (quality 82, short
/// side at most 2048 px) by the platform encoder, which writes a new file
/// with none of the source's metadata: no GPS position, capture time, camera
/// or serial number. The pixels are turned upright by the EXIF orientation
/// first, so the photo shows the right way up without it. When the encoder
/// is unavailable or fails (tests, a format the phone cannot decode) the
/// file goes through [copyWithoutMetadata] instead, which keeps a JPEG or
/// PNG without its metadata and refuses anything else.
Future<File> compressWithoutMetadata(File source, String targetPath) async {
  try {
    final result = await FlutterImageCompress.compressAndGetFile(
      source.path,
      targetPath,
      quality: 82,
      minWidth: 2048,
      minHeight: 2048,
      autoCorrectionAngle: true,
      keepExif: false,
    );
    if (result != null) return File(result.path);
  } on Object catch (e) {
    _log.warning(
      'compression failed (${e.runtimeType}), copying without metadata',
    );
  }
  return copyWithoutMetadata(source, targetPath);
}

/// Store rooted at a directory (the app store folder on device, see
/// `core/app_store.dart`; a temp directory in tests).
class LocalPhotoStore implements PhotoStore {
  /// Creates the store; [compressor] defaults to [compressWithoutMetadata].
  LocalPhotoStore({required this.root, PhotoCompressor? compressor})
    : compressor = compressor ?? compressWithoutMetadata;

  /// Supplies the root directory.
  final Future<Directory> Function() root;

  /// Compression step.
  final PhotoCompressor compressor;

  /// Relative path for an image id.
  static String relativePath(
    String clinicId,
    String patientId,
    String imageId,
  ) => 'clinics/$clinicId/patients/$patientId/images/$imageId.jpg';

  @override
  Future<StoredPhoto> save(
    File source, {
    required String clinicId,
    required String patientId,
    required String imageId,
  }) async {
    final rel = relativePath(clinicId, patientId, imageId);
    final target = await resolve(rel);
    await target.parent.create(recursive: true);
    final File stored;
    try {
      stored = await compressor(source, target.path);
    } on Object {
      // A refused or failed photo leaves nothing half-written behind.
      await deleteQuietly(target);
      rethrow;
    }
    final bytes = await stored.readAsBytes();
    return StoredPhoto(
      filePath: rel,
      sha256: sha256Hex(bytes),
      bytes: bytes.length,
    );
  }

  /// Absolute file for a stored path. An absolute path from an earlier build
  /// is used while it exists and is otherwise re-rooted by its `clinics/`
  /// tail, so a photo moved into the store folder is still found.
  @override
  Future<File> resolve(String filePath) =>
      resolveStoredFile(filePath, root: root, folder: 'clinics');
}

/// Stores a picked file and writes its [ImageRecord] with tooth tags, kind,
/// pre-operative flag and procedure link.
class PhotoSaver {
  /// Creates the saver.
  const PhotoSaver({
    required this.store,
    required this.clinical,
    required this.ctx,
  });

  /// File store.
  final PhotoStore store;

  /// Image records live here.
  final ClinicalRepository clinical;

  /// Actor for the write.
  final ActorContext ctx;

  /// Stores [source] and records it; returns the saved record.
  Future<ImageRecord> save({
    required File source,
    required String patientId,
    required ImageKind kind,
    List<ToothId> teeth = const [],
    bool isPreOperative = false,
    String? procedureId,
    String? visitId,
    String? note,
    DateTime? capturedAt,
    DateTime? now,
  }) async {
    final id = newId();
    final at = (now ?? DateTime.now()).toUtc();
    final stored = await store.save(
      source,
      clinicId: ctx.clinicId,
      patientId: patientId,
      imageId: id,
    );
    final sorted = [...teeth]..sort();
    return clinical.addImage(
      ctx,
      ImageRecord(
        id: id,
        clinicId: ctx.clinicId,
        patientId: patientId,
        visitId: visitId,
        kind: kind,
        filePath: stored.filePath,
        capturedAt: (capturedAt ?? at).toUtc(),
        teeth: sorted,
        isPreOperative: isPreOperative,
        procedureId: procedureId,
        note: note == null || note.trim().isEmpty ? null : note.trim(),
        sha256: stored.sha256,
        createdAt: at,
      ),
    );
  }
}
