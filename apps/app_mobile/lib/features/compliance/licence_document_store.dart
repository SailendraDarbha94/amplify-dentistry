import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_store.dart';
import 'package:ampdent_mobile/core/image_metadata.dart';
import 'package:ampdent_mobile/core/stored_file_path.dart';
import 'package:ampdent_mobile/core/temp_files.dart';
import 'package:image_picker/image_picker.dart';

/// Captures or picks a photo of a licence document and writes it into the
/// app store folder (`core/app_store.dart`) without its metadata. The
/// licence row stores the store-relative path
/// (`licences/<licenceId>-<timestamp>.<ext>`), resolved against that folder
/// at read time so the scan survives an app-container move; absolute paths
/// from earlier builds are re-rooted by [resolve]. image_picker's own copy
/// of the pick, in the temporary directory, is deleted once the scan is in
/// the store.
class LicenceDocumentStore {
  /// Creates the store. [picker], [baseDirectory] and [tempRoots] (where
  /// image_picker's copies may be) are injectable for tests.
  LicenceDocumentStore({
    ImagePicker? picker,
    Future<Directory> Function()? baseDirectory,
    Future<List<Directory>> Function()? tempRoots,
    this.clock = DateTime.now,
  }) : _picker = picker ?? ImagePicker(),
       _baseDirectory = baseDirectory ?? appStoreDirectory,
       _tempRoots = tempRoots ?? temporaryRoots;

  final ImagePicker _picker;
  final Future<Directory> Function() _baseDirectory;
  final Future<List<Directory>> Function() _tempRoots;

  /// Clock for file names.
  final DateTime Function() clock;

  static const Logger _log = Logger('licence-documents');

  /// Opens the camera or gallery and stores the chosen image. Returns the
  /// stored path, or null when the user cancelled; throws as [store] does
  /// when the image cannot be stored.
  Future<String?> pickAndStore(
    ImageSource source, {
    required String licenceId,
  }) async {
    final XFile? picked;
    try {
      picked = await _picker.pickImage(
        source: source,
        imageQuality: 80,
        maxWidth: 2000,
        requestFullMetadata: false,
      );
    } on Object catch (e) {
      _log.warning('image pick failed', error: e);
      return null;
    }
    if (picked == null) return null;
    try {
      return await store(picked, licenceId: licenceId);
    } finally {
      // Stored or failed, the picker's copy is not needed: a retry picks
      // again. On Android a resized gallery pick also leaves the unscaled
      // copy in a <uuid>/ folder that only the launch sweep can find.
      await discardTemporaryCopy(picked.path, roots: _tempRoots);
    }
  }

  /// Store-relative path for a licence document.
  static String relativePath(String licenceId, int stamp, String ext) =>
      'licences/$licenceId-$stamp$ext';

  /// Absolute file for a stored path (relative or legacy absolute).
  Future<File> resolve(String path) =>
      resolveStoredFile(path, root: _baseDirectory, folder: 'licences');

  /// Writes [file] into the licences folder without its metadata and
  /// returns the store-relative path. image_picker's resize gives the scan
  /// the source's EXIF, GPS included, which `writeWithoutMetadata`
  /// (`core/image_metadata.dart`) drops. Anything but a JPEG or PNG is
  /// refused with a [FormatException] and nothing is stored.
  Future<String> store(XFile file, {required String licenceId}) async {
    final ext = _extensionOf(file.name.isEmpty ? file.path : file.name);
    final stamp = clock().toUtc().millisecondsSinceEpoch;
    final rel = relativePath(licenceId, stamp, ext);
    final target = await resolve(rel);
    await target.parent.create(recursive: true);
    await writeWithoutMetadata(await file.readAsBytes(), target.path);
    return rel;
  }

  static String _extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '.jpg';
    final ext = name.substring(dot).toLowerCase();
    return ext.length > 5 ? '.jpg' : ext;
  }
}
