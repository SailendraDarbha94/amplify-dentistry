/// Where a clinic file sits in the store folder and in the clinic's file
/// storage. Pure functions over the path a row carries.
library;

/// Folders of the store that hold clinic files (`app_store.dart`).
const List<String> _folders = ['clinics', 'licences', 'signatures'];

/// What a path segment may look like. No `..`, no hidden file, no
/// separator: a row can come from another phone, and its path decides which
/// file is read here and which is written.
final RegExp _segment = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

/// The store-relative form of [storedPath] (`clinics/...`, `licences/...`,
/// or an early build's `signatures/...`), or null when it does not point
/// into one of the store's file folders. Rows of early builds carry an
/// absolute path, which is cut at that folder.
String? storeRelativePath(String storedPath) {
  final path = storedPath.replaceAll(r'\', '/');
  final parts = path.split('/');
  final absolute = path.startsWith('/') || RegExp('^[A-Za-z]:/').hasMatch(path);
  final start = absolute ? parts.indexWhere(_folders.contains) : 0;
  if (start < 0 || !_folders.contains(parts[start])) return null;
  final tail = parts.sublist(start);
  if (tail.length < 2 || !tail.every(_segment.hasMatch)) return null;
  return tail.join('/');
}

/// Object name of a store-relative path in the clinic's bucket. The storage
/// policies look at the first folder, which is the clinic's id; a patient's
/// files follow under the patient's:
///
/// * `clinics/<clinic>/patients/<patient>/images/<id>.jpg` is kept as
///   `<clinic>/<patient>/images/<id>.jpg`,
/// * `licences/<file>` as `<clinic>/licences/<file>`.
String clinicObjectName(String relativePath, {required String clinicId}) {
  final parts = relativePath.split('/');
  if (parts.first != 'clinics') return '$clinicId/$relativePath';
  final rest = parts.skip(2).toList();
  if (rest.length > 1 && rest.first == 'patients') rest.removeAt(0);
  return [clinicId, ...rest].join('/');
}

/// Content type of a stored image, read from its first bytes because an
/// early file's name can say something else; null when it is neither a JPEG
/// nor a PNG, the only formats the store keeps.
String? imageContentType(List<int> bytes) {
  bool startsWith(List<int> magic) =>
      bytes.length > magic.length &&
      [for (var i = 0; i < magic.length; i++) bytes[i] == magic[i]]
          .every((same) => same);
  if (startsWith(const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (startsWith(const [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  return null;
}
