/// Copies the clinic's files (consent signatures, licence scans, clinical
/// photos) from this phone to the clinic's file storage, and fetches one
/// that another phone put there. Files are written once and never changed,
/// so a copy is never overwritten, and nothing here deletes a file, on the
/// phone or on the server.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_documents/ampdent_documents.dart' show sha256Hex;
import 'package:flutter/foundation.dart' show immutable;

import '../stored_file_path.dart';
import '../temp_files.dart' show isInside;
import 'clinic_file_names.dart';
import 'remote_file_store.dart';

const Logger _log = Logger('clinic-files');

/// How a backup run went.
@immutable
class FileBackupReport {
  /// Creates a report.
  const FileBackupReport({
    this.copied = 0,
    this.waiting = 0,
    this.refused = 0,
    this.photosKeptHere = 0,
    this.stoppedBy,
  });

  /// Files copied by this run.
  final int copied;

  /// Files on this phone still without a copy.
  final int waiting;

  /// Files on this phone the storage will not take.
  final int refused;

  /// Photos without a copy because photo copies are switched off.
  final int photosKeptHere;

  /// Files that would be lost with this phone.
  int get onlyHere => waiting + refused + photosKeptHere;

  /// Why the run stopped early, or null when it went through the list.
  final FileTransferFailure? stoppedBy;
}

/// A file of this phone that has no copy yet.
class _Waiting {
  const _Waiting(this.ref, this.name, this.file, this.size);

  final ClinicFileRef ref;
  final String name;
  final File file;
  final int size;
}

/// Runs the copies of one clinic, one file at a time.
class ClinicFileBackup {
  /// Creates the backup.
  const ClinicFileBackup({
    required this.index,
    required this.remote,
    required this.clinicId,
    required this.root,
    this.includePhotos = true,
    this.stillAllowed = _always,
  });

  /// Which files there are.
  final ClinicFileIndex index;

  /// The clinic's file storage.
  final RemoteFileStore remote;

  /// Clinic to copy.
  final String clinicId;

  /// The app store folder.
  final Future<Directory> Function() root;

  /// Whether photos are copied too, or only signatures and licence scans.
  final bool includePhotos;

  /// Asked before every file: false once the phone is signed out or acts
  /// for another account or clinic.
  final bool Function() stillAllowed;

  static bool _always() => true;

  /// Copies what is waiting: signatures first, then licence scans, then
  /// photos, the small ones first, so a poor connection saves what cannot
  /// be taken again and one large photo never holds up the rest.
  /// [onProgress] hears about each file before it goes.
  Future<FileBackupReport> run({
    void Function(int position, int total)? onProgress,
  }) async {
    final before = await _survey();
    final waiting = before.waiting;
    final refusedBefore = before.refused;
    var copied = 0;
    var refused = refusedBefore;
    FileTransferFailure? stoppedBy;
    for (final (i, item) in waiting.indexed) {
      if (!stillAllowed()) {
        stoppedBy = FileTransferFailure.noAccess;
        break;
      }
      onProgress?.call(i + 1, waiting.length);
      try {
        final bytes = await item.file.readAsBytes();
        final type = imageContentType(bytes);
        final problem = type == null
            ? 'format'
            : item.ref.sha256 != null && item.ref.sha256 != sha256Hex(bytes)
            ? 'changed'
            : null;
        if (problem != null) {
          throw FileTransferException(FileTransferFailure.refused, problem);
        }
        await remote.put(item.name, bytes, contentType: type!);
        await index.markCopied(item.ref.path);
        copied++;
      } on FileTransferException catch (e) {
        _log.warning('a ${item.ref.kind.name} was not copied: $e');
        if (e.failure != FileTransferFailure.refused) {
          stoppedBy = e.failure;
          break;
        }
        await index.markRefused(item.ref.path, e.code);
        refused++;
      } on FileSystemException catch (e) {
        _log.warning(
          'a ${item.ref.kind.name} could not be read: ${e.runtimeType}',
        );
        await index.markRefused(item.ref.path, 'unreadable');
        refused++;
      }
    }
    if (copied > 0) _log.info('copied $copied files');
    return FileBackupReport(
      copied: copied,
      waiting: waiting.length - copied - (refused - refusedBefore),
      refused: refused,
      photosKeptHere: before.photosKeptHere,
      stoppedBy: stoppedBy,
    );
  }

  /// What is waiting right now, without copying anything.
  Future<FileBackupReport> survey() async {
    final now = await _survey();
    return FileBackupReport(
      waiting: now.waiting.length,
      refused: now.refused,
      photosKeptHere: now.photosKeptHere,
    );
  }

  Future<({List<_Waiting> waiting, int refused, int photosKeptHere})>
  _survey() async {
    final store = await root();
    final copied = await index.copied();
    final refusedPaths = await index.refused();
    final waiting = <_Waiting>[];
    var refused = 0;
    var photosKeptHere = 0;
    for (final ref in await index.references(clinicId)) {
      if (copied.contains(ref.path)) continue;
      final relative = storeRelativePath(ref.path);
      if (relative == null) continue;
      final file = await resolveStoredFile(
        ref.path,
        root: () async => store,
        folder: relative.split('/').first,
      );
      // Not here: another phone took it, and that phone copies it.
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) continue;
      if (ref.kind == ClinicFileKind.photo && !includePhotos) {
        photosKeptHere++;
        continue;
      }
      if (refusedPaths.contains(ref.path)) {
        refused++;
        continue;
      }
      waiting.add(
        _Waiting(
          ref,
          clinicObjectName(relative, clinicId: clinicId),
          file,
          stat.size,
        ),
      );
    }
    waiting.sort((a, b) {
      final byKind = a.ref.kind.index.compareTo(b.ref.kind.index);
      return byKind != 0 ? byKind : a.size.compareTo(b.size);
    });
    return (waiting: waiting, refused: refused, photosKeptHere: photosKeptHere);
  }
}

/// Where a file asked for turned out to be.
enum FileFetchOutcome {
  /// On this phone, already or just fetched.
  here,

  /// Not on this phone and not in the storage yet: still on the phone that
  /// took it.
  notCopiedYet,

  /// Not on this phone, and the storage could not be asked.
  unreachable,

  /// The storage's copy is not the file the row describes.
  damaged,
}

/// Brings a file another phone took to this one, when it is asked for.
class ClinicFileFetcher {
  /// Creates the fetcher; without a [remote] (signed out, offline clinic)
  /// it only looks on this phone.
  ClinicFileFetcher({
    required this.index,
    required this.remote,
    required this.clinicId,
    required this.root,
  });

  /// Progress of the copies.
  final ClinicFileIndex index;

  /// The clinic's file storage, or null.
  final RemoteFileStore? remote;

  /// Clinic whose files these are.
  final String? clinicId;

  /// The app store folder.
  final Future<Directory> Function() root;

  final Map<String, Future<FileFetchOutcome>> _running = {};

  /// Makes sure the file at [storedPath] is on this phone. [sha256] is
  /// checked against what comes down when the row carries one.
  Future<FileFetchOutcome> ensureHere(String storedPath, {String? sha256}) =>
      _running[storedPath] ??= _ensure(storedPath, sha256).whenComplete(() {
        // A block, not an arrow: returning the removed future would make it
        // wait for itself.
        _running.remove(storedPath);
      });

  Future<FileFetchOutcome> _ensure(String storedPath, String? sha256) async {
    final relative = storeRelativePath(storedPath);
    if (relative == null) return FileFetchOutcome.notCopiedYet;
    final store = await root();
    final file = await resolveStoredFile(
      storedPath,
      root: () async => store,
      folder: relative.split('/').first,
    );
    if (await file.exists()) return FileFetchOutcome.here;
    final storage = remote;
    final clinic = clinicId;
    if (storage == null || clinic == null) return FileFetchOutcome.unreachable;
    final target = File('${store.path}/$relative');
    if (!isInside(target.path, store)) return FileFetchOutcome.notCopiedYet;
    final Uint8List? bytes;
    try {
      bytes = await storage.get(clinicObjectName(relative, clinicId: clinic));
    } on FileTransferException catch (e) {
      _log.warning('a file could not be fetched: $e');
      return FileFetchOutcome.unreachable;
    }
    if (bytes == null) return FileFetchOutcome.notCopiedYet;
    if (imageContentType(bytes) == null ||
        (sha256 != null && sha256 != sha256Hex(bytes))) {
      _log.warning('a fetched file does not match its record');
      return FileFetchOutcome.damaged;
    }
    // Written aside and renamed, so a killed app leaves no half file under
    // the real name.
    await target.parent.create(recursive: true);
    final partial = File('${target.path}.part');
    await partial.writeAsBytes(bytes, flush: true);
    await partial.rename(target.path);
    await index.markCopied(storedPath);
    return FileFetchOutcome.here;
  }
}
