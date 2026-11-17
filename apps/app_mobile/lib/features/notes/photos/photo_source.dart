import 'dart:io';

import 'package:ampdent_mobile/core/temp_files.dart';
import 'package:image_picker/image_picker.dart';

/// Where a photo comes from.
enum PhotoOrigin { camera, gallery }

/// Picks a photo file; the default implementation wraps `image_picker`,
/// tests inject a fake that returns a prepared file.
abstract class PhotoSource {
  /// Returns the picked file, or null when the user cancelled.
  Future<File?> pick(PhotoOrigin origin);

  /// Lets go of a file [pick] returned, once the app no longer needs it: the
  /// photo is in the store, was retaken, or was abandoned.
  Future<void> discard(File picked);
}

/// `image_picker` backed source. Full-resolution capture: the store
/// re-encodes the photo without its metadata (`compressWithoutMetadata`).
/// image_picker hands back a copy in the temporary directory (`cache/` on
/// Android, `tmp/` on iOS), EXIF and GPS included, which [discard] deletes.
class ImagePickerPhotoSource implements PhotoSource {
  /// Creates the source; [tempRoots] are where image_picker's copies may be
  /// (the platform's temporary directories unless a test passes others).
  const ImagePickerPhotoSource({this.tempRoots = temporaryRoots});

  /// Temporary directories a picked copy may be deleted from.
  final Future<List<Directory>> Function() tempRoots;

  @override
  Future<File?> pick(PhotoOrigin origin) async {
    final picked = await ImagePicker().pickImage(
      source: origin == PhotoOrigin.camera
          ? ImageSource.camera
          : ImageSource.gallery,
      // The store keeps none of it, so the picker need not ask for more.
      requestFullMetadata: false,
    );
    return picked == null ? null : File(picked.path);
  }

  @override
  Future<void> discard(File picked) async {
    await discardTemporaryCopy(picked.path, roots: tempRoots);
  }
}

/// Source that always returns the same file (tests and previews).
class FixedPhotoSource implements PhotoSource {
  /// Creates a source returning [file].
  const FixedPhotoSource(this.file);

  /// The file to return; null simulates a cancelled picker.
  final File? file;

  @override
  Future<File?> pick(PhotoOrigin origin) async => file;

  /// The file belongs to whoever made the source; it is kept.
  @override
  Future<void> discard(File picked) async {}
}
