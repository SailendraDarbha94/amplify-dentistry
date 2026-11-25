/// Temporary copies of clinic data, and how the app keeps them short-lived.
///
/// Clinic files proper live in the store folder (`app_store.dart`). This
/// file is about the copies made on the way in and out of it:
/// - files the app writes for the share sheet go into a fresh
///   `ampdent-share/<id>/` folder under the temporary directory, deleted
///   when the share sheet closes ([withStagingFolder]);
/// - image_picker's copy of a camera shot or a gallery pick is deleted once
///   the store holds its own ([discardTemporaryCopy]);
/// - whatever a crash, a killed process or an older build left behind is
///   swept at the next launch (`temp_sweep.dart`).
///
/// Nothing here ever deletes outside the temporary directories. README.md,
/// "Where data lives", lists every location.
library;

import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:path_provider/path_provider.dart';

const Logger _log = Logger('temp-files');

/// Folder under the temporary directory for files on their way to the share
/// sheet. Each share gets its own `<id>/` folder inside it.
const String shareStagingFolder = 'ampdent-share';

/// Matches a name that is exactly a UUID, the way image_picker (Android
/// gallery copies), share_plus (`XFile.fromData`) and [newId] name the
/// folders and files they create.
final RegExp uuidName = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// The temporary directories the app and its plugins write to:
/// path_provider's (`cache/` on Android, `Library/Caches` on iOS) and, on
/// iOS, the container's `tmp/` (`NSTemporaryDirectory`), where image_picker
/// and printing write. Phone backups include neither.
Future<List<Directory>> temporaryRoots() async {
  final roots = [await getTemporaryDirectory()];
  if (Platform.isIOS) {
    // tmp/ sits next to Library/ in the app container; path_provider has no
    // call for it.
    final tmp = Directory('${(await getLibraryDirectory()).parent.path}/tmp');
    if (await tmp.exists()) roots.add(tmp);
  }
  return roots;
}

/// `<temporary directory>/ampdent-share`, where shared files are staged.
Future<Directory> shareStagingRoot() async =>
    Directory('${(await getTemporaryDirectory()).path}/$shareStagingFolder');

/// Runs [use] with a new, empty folder under [root] and deletes the folder,
/// with everything [use] wrote into it, once [use] completes or throws.
Future<T> withStagingFolder<T>(
  Future<T> Function(Directory folder) use, {
  Future<Directory> Function() root = shareStagingRoot,
}) async {
  final folder = Directory('${(await root()).path}/${newId()}');
  await folder.create(recursive: true);
  try {
    return await use(folder);
  } finally {
    await deleteQuietly(folder);
  }
}

/// [name] as one safe path segment: every run of characters outside
/// `A-Z a-z 0-9 . _ -` becomes `-` (an invoice number's `/`, a space) and
/// leading dots and dashes go; [fallback] when nothing is left.
String safeFileName(String name, {String fallback = 'file'}) {
  final cleaned = name
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
      .replaceFirst(RegExp(r'^[.-]+'), '');
  return cleaned.isEmpty ? fallback : cleaned;
}

/// Deletes whatever is at [entity]'s path, a folder with everything in it;
/// links are deleted, never followed. Returns whether nothing is left there.
/// A failure is logged without the path (file names carry patient numbers)
/// and never thrown.
Future<bool> deleteQuietly(FileSystemEntity entity) async {
  try {
    final type = await FileSystemEntity.type(entity.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return true;
    await entity.delete(recursive: true);
    return true;
  } on FileSystemException catch (e) {
    _log.warning(
      'could not delete a temporary copy: ${e.osError?.message ?? e.message}',
    );
    return false;
  }
}

/// Deletes a picker's copy at [path] once the app holds its own: the file,
/// and on Android the `<uuid>/` folder image_picker made for a gallery pick
/// once that is empty. Only a path inside one of [roots] is touched, so an
/// original a picker might ever hand back is never deleted. Returns whether
/// the copy is gone.
Future<bool> discardTemporaryCopy(
  String path, {
  Future<List<Directory>> Function() roots = temporaryRoots,
}) async {
  final List<Directory> temporary;
  try {
    temporary = await roots();
  } on Object catch (e) {
    _log.warning('no temporary directory; the picked copy stays', error: e);
    return false;
  }
  Directory? root;
  for (final candidate in temporary) {
    if (isInside(path, candidate)) {
      root = candidate;
      break;
    }
  }
  if (root == null) {
    _log.warning('picked file is outside the temporary directories; kept');
    return false;
  }
  final parent = File(path).parent;
  if (!await deleteQuietly(File(path))) return false;
  if (uuidName.hasMatch(entryName(parent.path)) &&
      samePath(parent.parent.path, root.path)) {
    try {
      if (await parent.list().isEmpty) await parent.delete();
    } on FileSystemException {
      // Not empty after all, or already gone: the launch sweep has it.
    }
  }
  return true;
}

/// Last segment of [path].
String entryName(String path) {
  final normalised = path.replaceAll('\\', '/');
  final trimmed = normalised.endsWith('/')
      ? normalised.substring(0, normalised.length - 1)
      : normalised;
  return trimmed.substring(trimmed.lastIndexOf('/') + 1);
}

/// [path] made absolute, with `.` and `..` folded and links resolved as far
/// as the path exists (iOS reports the app container both as `/var/...` and
/// as `/private/var/...`).
String canonicalPath(String path) {
  final absolute = _fold(File(path).absolute.path);
  var head = absolute;
  final tail = <String>[];
  while (true) {
    try {
      final resolved = File(head).resolveSymbolicLinksSync();
      return _fold([resolved, ...tail.reversed].join('/'));
    } on FileSystemException {
      final slash = head.lastIndexOf('/');
      if (slash <= 0) return absolute;
      tail.add(head.substring(slash + 1));
      head = head.substring(0, slash);
    }
  }
}

/// Whether [path] lies strictly inside [root] (not [root] itself).
bool isInside(String path, Directory root) {
  final dir = canonicalPath(root.path);
  return canonicalPath(path).startsWith(dir == '/' ? '/' : '$dir/');
}

/// Whether [a] and [b] name the same place.
bool samePath(String a, String b) => canonicalPath(a) == canonicalPath(b);

String _fold(String path) {
  final parts = <String>[];
  for (final part in path.replaceAll('\\', '/').split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(part);
  }
  return '/${parts.join('/')}';
}
