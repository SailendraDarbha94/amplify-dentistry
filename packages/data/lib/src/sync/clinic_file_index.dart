/// Which files the clinic's rows point to, and which of them this phone has
/// already copied to the clinic's file storage. The rows sync through the
/// outbox; the files behind them (photos, consent signatures, licence
/// scans) are copied by the app (`lib/core/clinic_files/`), which keeps its
/// progress here, in `sync_state`, so no table changes.
library;

import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'sync_state_repository.dart';

/// What a file is; the order is the order they are copied in. A signature
/// is evidence that cannot be taken again and weighs a few kilobytes, a
/// photo about a megabyte.
enum ClinicFileKind { signature, licence, photo }

/// One file a row of the clinic points to.
class ClinicFileRef {
  /// Creates a reference.
  const ClinicFileRef({required this.kind, required this.path, this.sha256});

  /// What it is.
  final ClinicFileKind kind;

  /// Path as the row stores it: relative to the store folder, or absolute
  /// on rows of early builds.
  final String path;

  /// Hex SHA-256 of the file when the row carries one.
  final String? sha256;

  @override
  String toString() => 'ClinicFileRef(${kind.name})';
}

/// Name (without its extension) of the signature a patient drew when they
/// accepted plan [planId]. The plan's row holds the drawing's hash and no
/// path, so the name is worked out from the plan.
String planSignatureName(String planId) => 'plan-$planId';

/// Lists the files of a clinic and records what happened to their copies.
class ClinicFileIndex {
  /// Creates the index over [db].
  ClinicFileIndex(this.db) : _state = DriftSyncStateRepository(db);

  /// Database.
  final AppDatabase db;
  final SyncStateRepository _state;

  static const String _copied = 'file.copied.';
  static const String _refused = 'file.refused.';

  /// Every file the rows of [clinicId] point to, each path once, in the
  /// order of [ClinicFileKind].
  Future<List<ClinicFileRef>> references(String clinicId) async {
    final byPath = <String, ClinicFileRef>{};
    void add(ClinicFileKind kind, String? path, [String? sha256]) {
      if (path == null || path.isEmpty) return;
      byPath[path] ??= ClinicFileRef(kind: kind, path: path, sha256: sha256);
    }

    final consents = db.consentRecords;
    final signatures =
        await (db.selectOnly(consents)
              ..addColumns([consents.signatureImagePath])
              ..where(
                consents.clinicId.equals(clinicId) &
                    consents.signatureImagePath.isNotNull(),
              ))
            .get();
    for (final row in signatures) {
      add(ClinicFileKind.signature, row.read(consents.signatureImagePath));
    }
    final plans = db.treatmentPlans;
    final accepted =
        await (db.selectOnly(plans)
              ..addColumns([
                plans.id,
                plans.patientId,
                plans.acceptedSignatureHash,
              ])
              ..where(
                plans.clinicId.equals(clinicId) &
                    plans.acceptedSignatureHash.isNotNull(),
              ))
            .get();
    for (final row in accepted) {
      add(
        ClinicFileKind.signature,
        'clinics/$clinicId/patients/${row.read(plans.patientId)}/signatures/'
        '${planSignatureName(row.read(plans.id)!)}.png',
        row.read(plans.acceptedSignatureHash),
      );
    }
    final licences = db.licences;
    final scans =
        await (db.selectOnly(licences)
              ..addColumns([licences.documentPath])
              ..where(
                licences.clinicId.equals(clinicId) &
                    licences.documentPath.isNotNull(),
              ))
            .get();
    for (final row in scans) {
      add(ClinicFileKind.licence, row.read(licences.documentPath));
    }
    final images = db.imageRecords;
    final photos =
        await (db.selectOnly(images)
              ..addColumns([images.filePath, images.sha256])
              ..where(images.clinicId.equals(clinicId)))
            .get();
    for (final row in photos) {
      add(
        ClinicFileKind.photo,
        row.read(images.filePath),
        row.read(images.sha256),
      );
    }
    return byPath.values.toList();
  }

  /// Paths whose copy is known to be in the clinic's file storage.
  Future<Set<String>> copied() => _paths(_copied);

  /// Paths the storage refused for good, or whose file no longer matches
  /// its row; left alone until [clearRefused].
  Future<Set<String>> refused() => _paths(_refused);

  /// The copy of [path] is in the storage.
  Future<void> markCopied(String path) => db.transaction(() async {
    await _state.writeInstant('$_copied$path', DateTime.now());
    if (await _state.read('$_refused$path') != null) {
      await _state.write('$_refused$path', null);
    }
  });

  /// The storage will not take [path]; [reason] is a status code or a word,
  /// never text from the file or the row.
  Future<void> markRefused(String path, String reason) =>
      _state.write('$_refused$path', reason);

  /// Lets every refused file be tried again.
  Future<void> clearRefused() => db.transaction(() async {
    for (final path in await refused()) {
      await _state.write('$_refused$path', null);
    }
  });

  Future<Set<String>> _paths(String prefix) async {
    final t = db.syncStates;
    final rows =
        await (db.selectOnly(t)
              ..addColumns([t.stateKey])
              ..where(t.stateKey.like('$prefix%') & t.value.isNotNull()))
            .get();
    return {
      for (final row in rows) row.read(t.stateKey)!.substring(prefix.length),
    };
  }
}
