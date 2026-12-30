/// Where unapproved dictations wait between launches: one small JSON file
/// each in the store folder (`core/app_store.dart`), under the clinic's own
/// folder, `clinics/<clinic>/dantai/`. So a dictation outlives the app being
/// closed, no phone backup copies it, it never syncs, and it leaves the
/// phone with the clinic's other files when the local store is discarded
/// (`core/local_store_wipe.dart`). The database next to it is not encrypted
/// either; both rely on the phone's own storage protection and the app lock.
library;

import 'dart:convert';
import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'kept_dictation.dart';

/// Keeps the dictations that are waiting for approval. The key is the
/// clinic and the patient; null is the dictation started from the home
/// screen, whose file has not been chosen yet.
abstract class DictationStore {
  /// The dictation kept for [patientId], or null when there is none or it
  /// cannot be read.
  Future<KeptDictation?> read(String clinicId, String? patientId);

  /// Keeps [kept], replacing what was kept for its patient.
  Future<void> write(String clinicId, KeptDictation kept);

  /// Removes what is kept for [patientId]; succeeds when there is nothing.
  Future<void> delete(String clinicId, String? patientId);

  /// Every dictation kept for the clinic.
  Future<List<KeptDictation>> all(String clinicId);

  /// Removes the dictations that have waited longer than
  /// [KeptDictation.maxAge] at [now], in every clinic's folder.
  Future<void> removeExpired(DateTime now);
}

/// [DictationStore] in memory: for tests, and for a launch that was given
/// no store folder. It keeps a dictation only as long as the app runs.
class MemoryDictationStore implements DictationStore {
  /// What files would hold, by clinic and patient.
  final Map<(String, String?), KeptDictation> kept = {};

  /// How often [write] ran.
  int writes = 0;

  @override
  Future<KeptDictation?> read(String clinicId, String? patientId) async =>
      kept[(clinicId, patientId)];

  @override
  Future<void> write(String clinicId, KeptDictation dictation) async {
    writes++;
    // Through JSON, as a file would: what does not survive it is not kept.
    kept[(clinicId, dictation.patientId)] = KeptDictation.fromJson(
      jsonDecode(jsonEncode(dictation.toJson())),
    )!;
  }

  @override
  Future<void> delete(String clinicId, String? patientId) async {
    kept.remove((clinicId, patientId));
  }

  @override
  Future<List<KeptDictation>> all(String clinicId) async => [
    for (final MapEntry(:key, :value) in kept.entries)
      if (key.$1 == clinicId) value,
  ];

  @override
  Future<void> removeExpired(DateTime now) async =>
      kept.removeWhere((_, value) => value.isExpired(now));
}

/// [DictationStore] in `<store folder>/clinics/<clinic>/dantai/`.
class FileDictationStore implements DictationStore {
  /// Creates a store under the folder [root] resolves to (the app's store
  /// folder).
  FileDictationStore(this._root);

  /// Folder inside the clinic's folder.
  static const String folder = 'dantai';

  /// File of the dictation that has no patient yet.
  static const String homeFile = 'no-patient.json';

  static const Logger _log = Logger('dantai');

  /// Ids are UUIDs made on the phone; anything else is not turned into a
  /// path.
  static final RegExp _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  final Future<Directory> Function() _root;

  Future<Directory?> _folder(String clinicId) async {
    if (!_id.hasMatch(clinicId)) return null;
    return Directory('${(await _root()).path}/clinics/$clinicId/$folder');
  }

  Future<File?> _file(String clinicId, String? patientId) async {
    final dir = await _folder(clinicId);
    if (dir == null) return null;
    if (patientId == null) return File('${dir.path}/$homeFile');
    if (!_id.hasMatch(patientId)) return null;
    return File('${dir.path}/patient-$patientId.json');
  }

  /// A file that cannot be read as a dictation is removed: it would never
  /// be shown, and nothing would ever clear it.
  Future<KeptDictation?> _parse(File file) async {
    try {
      final kept = KeptDictation.fromJson(
        jsonDecode(await file.readAsString()),
      );
      if (kept != null) return kept;
    } on Object catch (e) {
      _log.warning('a kept dictation could not be read (${e.runtimeType})');
    }
    await _remove(file);
    return null;
  }

  Future<void> _remove(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (e) {
      _log.warning('a kept dictation could not be removed (${e.runtimeType})');
    }
  }

  @override
  Future<KeptDictation?> read(String clinicId, String? patientId) async {
    try {
      final file = await _file(clinicId, patientId);
      if (file == null || !await file.exists()) return null;
      final kept = await _parse(file);
      // A file moved by hand to another patient's name is not theirs.
      return kept?.patientId == patientId ? kept : null;
    } on Object catch (e) {
      _log.warning('no kept dictation (${e.runtimeType})');
      return null;
    }
  }

  /// Writes beside the file and renames over it, so a launch never reads
  /// half a dictation.
  @override
  Future<void> write(String clinicId, KeptDictation kept) async {
    final file = await _file(clinicId, kept.patientId);
    if (file == null) return;
    await file.parent.create(recursive: true);
    final next = File('${file.path}.next');
    await next.writeAsString(jsonEncode(kept.toJson()), flush: true);
    await next.rename(file.path);
  }

  @override
  Future<void> delete(String clinicId, String? patientId) async {
    final file = await _file(clinicId, patientId);
    if (file != null) await _remove(file);
  }

  @override
  Future<List<KeptDictation>> all(String clinicId) async {
    try {
      final dir = await _folder(clinicId);
      if (dir == null || !await dir.exists()) return const [];
      return [
        await for (final entry in dir.list(followLinks: false))
          if (entry is File && entry.path.endsWith('.json'))
            ?await _parse(entry),
      ];
    } on Object catch (e) {
      _log.warning('kept dictations could not be listed (${e.runtimeType})');
      return const [];
    }
  }

  @override
  Future<void> removeExpired(DateTime now) async {
    try {
      final clinics = Directory('${(await _root()).path}/clinics');
      if (!await clinics.exists()) return;
      await for (final clinic in clinics.list(followLinks: false)) {
        final dir = Directory('${clinic.path}/$folder');
        if (clinic is! Directory || !await dir.exists()) continue;
        await for (final entry in dir.list(followLinks: false)) {
          if (entry is! File) continue;
          // A half-written file from a launch that was cut short.
          if (entry.path.endsWith('.next')) {
            await _remove(entry);
          } else if (entry.path.endsWith('.json')) {
            final kept = await _parse(entry);
            if (kept != null && kept.isExpired(now)) await _remove(entry);
          }
        }
      }
    } on Object catch (e) {
      _log.warning('old dictations were not cleared (${e.runtimeType})');
    }
  }
}

/// Where unapproved dictations are kept. `main` supplies the file store;
/// without it (tests, a launch with no store folder) they last only as
/// long as the app runs.
final Provider<DictationStore> dictationStoreProvider =
    Provider<DictationStore>((ref) => MemoryDictationStore());

/// Writes one session's dictation to the store: the latest state last, one
/// write at a time, and a removal when there is nothing to keep. A failed
/// write is logged and the dictation stays in memory as before.
class DictationKeeper {
  /// Creates the keeper of [patientId]'s dictation in [clinicId].
  DictationKeeper(this._store, this.clinicId, this.patientId);

  static const Logger _log = Logger('dantai');

  final DictationStore _store;

  /// The clinic.
  final String clinicId;

  /// The patient; null for the home-screen dictation.
  final String? patientId;

  KeptDictation? _wanted;
  String? _asked;
  bool _dirty = false;
  bool _running = false;
  Future<void> _last = Future<void>.value();

  /// Whether the store may hold something for this patient.
  bool _stored = true;

  /// What the store holds for this patient, or null: nothing, unreadable,
  /// or older than [KeptDictation.maxAge] at [now] (then it is removed).
  Future<KeptDictation?> read(DateTime now) async {
    final kept = await _store.read(clinicId, patientId);
    if (kept == null) {
      _stored = false;
      return null;
    }
    if (kept.isExpired(now) || kept.isEmpty) {
      keep(null);
      return null;
    }
    return kept;
  }

  /// Keeps [dictation], or removes what is kept when it is null. Asking
  /// again for what was asked last (the session changed, the dictation
  /// did not) writes nothing.
  void keep(KeptDictation? dictation) {
    final asked = dictation == null ? null : jsonEncode(dictation.toJson());
    if (dictation == null ? !_stored && !_dirty : asked == _asked) return;
    _asked = asked;
    _wanted = dictation;
    _dirty = true;
    if (_running) return;
    _running = true;
    _last = _run();
  }

  /// Completes once everything asked for so far is in the store.
  Future<void> get settled => _last;

  Future<void> _run() async {
    try {
      while (_dirty) {
        _dirty = false;
        final wanted = _wanted;
        try {
          if (wanted == null) {
            await _store.delete(clinicId, patientId);
            _stored = false;
          } else {
            _stored = true;
            await _store.write(clinicId, wanted);
          }
        } on Object catch (e) {
          _log.warning('the dictation was not kept (${e.runtimeType})');
        }
      }
    } finally {
      _running = false;
    }
  }
}
