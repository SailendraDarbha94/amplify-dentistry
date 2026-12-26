/// Providers of the clinic file copies: when they run, how far they are,
/// and the fetch of a file another phone took. They follow the sync
/// engine: no engine (signed out, offline clinic, tests) means no copies.
library;

import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import 'clinic_file_backup.dart';
import 'remote_file_store.dart';

const Logger _log = Logger('clinic-files');

/// Whether this build copies clinical photos to the clinic's file storage,
/// from `PHOTO_BACKUP` in `env.json` (on unless it says `false`). Photos
/// fill a project's storage at about a megabyte each, and Supabase stops
/// serving a project that stays over its plan, record sync included, so the
/// project's owner can turn them off. Signatures and licence scans, a few
/// kilobytes to a few hundred, are always copied.
final Provider<bool> photoBackupProvider = Provider<bool>(
  (ref) =>
      const String.fromEnvironment('PHOTO_BACKUP').trim().toLowerCase() !=
      'false',
);

/// Index over the local database.
final Provider<ClinicFileIndex> clinicFileIndexProvider =
    Provider<ClinicFileIndex>(
      (ref) => ClinicFileIndex(ref.watch(databaseProvider)),
    );

/// The clinic's file storage, or null while nothing syncs.
final Provider<RemoteFileStore?> remoteFileStoreProvider =
    Provider<RemoteFileStore?>((ref) {
      final engine = ref.watch(syncEngineProvider);
      return engine is SupabaseSyncEngine
          ? SupabaseFileStore(engine.client)
          : null;
    });

/// Fetches files other phones took.
final Provider<ClinicFileFetcher> clinicFileFetcherProvider =
    Provider<ClinicFileFetcher>(
      (ref) => ClinicFileFetcher(
        index: ref.watch(clinicFileIndexProvider),
        remote: ref.watch(remoteFileStoreProvider),
        clinicId: ref.watch(currentClinicIdProvider),
        root: ref.watch(appStoreDirectoryProvider),
      ),
    );

/// Progress of the copies for the account page.
@immutable
class FileBackupState {
  /// Creates a state.
  const FileBackupState({this.last, this.position = 0, this.total = 0});

  /// How things stood when last looked at; null until then, so the page
  /// never says "all copied" before it knows.
  final FileBackupReport? last;

  /// File being copied, counted from 1; 0 while nothing runs.
  final int position;

  /// Files in the current run.
  final int total;

  /// Whether a file is on its way.
  bool get isRunning => position > 0;
}

/// Runs the copies after each sync and on request.
class FileBackupNotifier extends Notifier<FileBackupState> {
  Future<void>? _running;

  @override
  FileBackupState build() {
    ref.watch(currentClinicIdProvider);
    return const FileBackupState();
  }

  ClinicFileBackup? _backup() {
    final remote = ref.read(remoteFileStoreProvider);
    final clinicId = ref.read(currentClinicIdProvider);
    if (remote == null || clinicId == null) return null;
    return ClinicFileBackup(
      index: ref.read(clinicFileIndexProvider),
      remote: remote,
      clinicId: clinicId,
      root: ref.read(appStoreDirectoryProvider),
      includePhotos: ref.read(photoBackupProvider),
      // Another account, another clinic or a sign-out replaces the engine
      // and with it the store.
      stillAllowed: () =>
          ref.mounted && identical(ref.read(remoteFileStoreProvider), remote),
    );
  }

  /// Copies what is waiting; a second call while one runs joins it.
  Future<void> run() => _running ??= _run().whenComplete(() => _running = null);

  /// Tries the refused files again with the rest.
  Future<void> retryRefused() async {
    await ref.read(clinicFileIndexProvider).clearRefused();
    await run();
  }

  /// Counts what is waiting, for the page that shows it.
  Future<void> refresh() async {
    if (_running != null) return;
    final backup = _backup();
    if (backup == null) return;
    final now = await backup.survey();
    if (!ref.mounted || _running != null) return;
    state = FileBackupState(
      last: FileBackupReport(
        waiting: now.waiting,
        refused: now.refused,
        photosKeptHere: now.photosKeptHere,
        stoppedBy: now.waiting == 0 ? null : state.last?.stoppedBy,
      ),
    );
  }

  Future<void> _run() async {
    final backup = _backup();
    if (backup == null) return;
    try {
      final report = await backup.run(
        onProgress: (position, total) {
          if (!ref.mounted) return;
          state = FileBackupState(
            last: state.last,
            position: position,
            total: total,
          );
        },
      );
      if (ref.mounted) state = FileBackupState(last: report);
    } on Object catch (e) {
      // A failure here never reaches the sync; the next run looks again.
      _log.warning('the file copies stopped: ${e.runtimeType}');
      if (ref.mounted) state = FileBackupState(last: state.last);
    }
  }
}

/// The file copies.
final NotifierProvider<FileBackupNotifier, FileBackupState> fileBackupProvider =
    NotifierProvider<FileBackupNotifier, FileBackupState>(
      FileBackupNotifier.new,
    );
