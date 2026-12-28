/// The Drift database: every table, the migration strategy and the two
/// constructors (on-device file, in-memory for tests).
///
/// `app_database.g.dart` is generated and gitignored; regenerate it with
/// `dart run melos run gen` from the repo root (or
/// `dart run build_runner build --delete-conflicting-outputs` in
/// `packages/data`).
library;

import 'dart:convert';
import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../seed/seeder.dart';
import 'converters.dart';
import 'estimate_snapshot_converter.dart';
import 'tables_billing.dart';
import 'tables_chart.dart';
import 'tables_clinic.dart';
import 'tables_misc.dart';
import 'tables_patient.dart';
import 'tables_sync.dart';

part 'app_database.g.dart';

/// Local SQLite store. Open with [AppDatabase.open] in the app and
/// [AppDatabase.inMemory] in tests.
@DriftDatabase(
  tables: [
    Clinics,
    Chairs,
    ClinicMembers,
    Settings,
    SyncOutbox,
    AuditEvents,
    Patients,
    Appointments,
    Visits,
    MedicalHistories,
    ClinicalNotes,
    ImageRecords,
    ConsentRecords,
    DataConsents,
    ToothStateRecords,
    Findings,
    CatalogItems,
    Procedures,
    TreatmentPlans,
    TreatmentPlanLines,
    Estimates,
    PerioExams,
    PerioSiteReadings,
    ImplantRecords,
    Invoices,
    Payments,
    Adjustments,
    LedgerEntries,
    Recalls,
    Labs,
    LabCases,
    Drugs,
    Prescriptions,
    MessageLogs,
    SterilisationCycles,
    Licences,
    SyncStates,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Opens (creating if needed) the on-device database file [fileName] of
  /// [name] through `drift_flutter`, in the folder [directory] returns. When
  /// [directory] is null `drift_flutter` falls back to the platform documents
  /// directory; the app passes its store folder, which the phone's own
  /// backups leave out (apps/app_mobile/README.md, "Phone backups").
  ///
  /// TODO(security): the file is written unencrypted and relies on the OS
  /// sandbox and device lock alone. Chosen approach: SQLCipher through
  /// drift's encrypted `NativeDatabase` (`sqlcipher_flutter_libs` +
  /// `PRAGMA key` in `setup`, key held in the platform keystore), switched
  /// on once PowerSync confirms it can attach to a SQLCipher database.
  /// Tracked in packages/data/README.md ("Encryption at rest").
  AppDatabase.open(
    String name, {
    Future<Directory> Function()? directory,
    bool seedOnOpen = true,
  }) : this.fromExecutor(
         driftDatabase(
           name: name,
           native: directory == null
               ? null
               : DriftNativeOptions(databaseDirectory: directory),
         ),
         seedOnOpen: seedOnOpen,
       );

  /// The file `drift_flutter` keeps the database [name] in, inside the
  /// directory passed to [AppDatabase.open]. SQLite runs in its default
  /// rollback-journal mode, so the only other file is a short-lived
  /// `<fileName>-journal` during a write (or a hot journal after a crash,
  /// which must stay next to the file).
  static String fileName(String name) => '$name.sqlite';

  /// An in-memory database for tests. Seeds the global catalogue and drug
  /// master on open unless [seedOnOpen] is false.
  AppDatabase.inMemory({bool seedOnOpen = true})
    : this.fromExecutor(NativeDatabase.memory(), seedOnOpen: seedOnOpen);

  /// Wraps an arbitrary executor (used by the named constructors).
  AppDatabase.fromExecutor(super.executor, {this.seedOnOpen = true});

  /// Whether `beforeOpen` seeds the global procedure catalogue and drug
  /// master when they are empty.
  final bool seedOnOpen;

  static const Logger _log = Logger('AppDatabase');

  /// Rows written before v3 stored furcation as the BPE code `*`; the code
  /// no longer exists, so move the marker into `bpe_furcation` and drop it
  /// from the code map (the sextant keeps no numeric code). Part of the v4
  /// upgrade; public only so the rewrite can be exercised in tests.
  Future<void> migrateLegacyBpeFurcation() async {
    final rows = await customSelect(
      'SELECT id, bpe, bpe_furcation FROM perio_exams '
      "WHERE bpe LIKE '%\"*\"%' OR bpe LIKE '%\"furcation\"%'",
    ).get();
    for (final row in rows) {
      final bpeJson = jsonDecode(row.read<String>('bpe'));
      final flagged = {
        ...const SextantSetConverter().fromSql(
          row.readNullable<String>('bpe_furcation') ?? '[]',
        ),
        ...legacyBpeFurcationFromJson(bpeJson),
      };
      await customUpdate(
        'UPDATE perio_exams SET bpe = ?, bpe_furcation = ? WHERE id = ?',
        variables: [
          Variable<String>(
            const BpeMapConverter().toSql(bpeMapFromJson(bpeJson)),
          ),
          Variable<String>(const SextantSetConverter().toSql(flagged)),
          Variable<String>(row.read<String>('id')),
        ],
        updates: {perioExams},
      );
    }
  }

  /// v6 backfill: rows queued before `message_logs.provider` and
  /// `opt_in_reason` existed stamped both inside `variables` under
  /// `_provider` / `_opt_in_reason` (`LegacyMessageLogKeys`). Copies the
  /// stamps into the real columns where those are still null; the stamps
  /// stay in `variables` (the server trigger still reads them, and an older
  /// build may read the row). Public only so the rewrite can be tested.
  Future<int> migrateLegacyMessageLogStamps() async {
    var changed = 0;
    for (final (column, key) in [
      ('provider', LegacyMessageLogKeys.provider),
      ('opt_in_reason', LegacyMessageLogKeys.optInReason),
    ]) {
      final valid = column == 'provider'
          ? ' AND json_extract(variables, ?) IN '
                "('deeplink', 'cloud_api', 'sms_gateway')"
          : '';
      changed += await customUpdate(
        'UPDATE message_logs SET $column = json_extract(variables, ?) '
        'WHERE $column IS NULL AND json_valid(variables) '
        'AND json_extract(variables, ?) IS NOT NULL$valid',
        variables: [
          Variable<String>('\$.$key'),
          Variable<String>('\$.$key'),
          if (valid.isNotEmpty) Variable<String>('\$.$key'),
        ],
        updates: {messageLogs},
      );
    }
    return changed;
  }

  /// Adds [column] to [table] unless the file has it already: `ALTER TABLE`
  /// refuses a second time, and the app would then not open the clinic's
  /// records at all.
  Future<void> _addColumnIfMissing(
    Migrator m,
    TableInfo<Table, Object?> table,
    GeneratedColumn<Object> column,
  ) async {
    final found = await customSelect(
      'SELECT 1 FROM pragma_table_info(?) WHERE name = ?',
      variables: [
        Variable<String>(table.actualTableName),
        Variable<String>(column.name),
      ],
    ).get();
    if (found.isEmpty) await m.addColumn(table, column);
  }

  @override
  int get schemaVersion => 9;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
    onUpgrade: (m, from, to) async {
      // Every step may meet a file it has already run on. An older build
      // installed over a newer one opens the file as it is and writes its
      // own, lower version into it; the next update then starts again from
      // there. So a step only adds what is missing, and what it rewrites it
      // may rewrite twice.
      if (from < 2) {
        // v2: the treating dentist is frozen on every issued invoice.
        await _addColumnIfMissing(m, invoices, invoices.dentistId);
        await _addColumnIfMissing(m, invoices, invoices.dentistName);
        await _addColumnIfMissing(m, invoices, invoices.dentistQualifications);
        await _addColumnIfMissing(
          m,
          invoices,
          invoices.dentistRegistrationNumber,
        );
        await _addColumnIfMissing(
          m,
          invoices,
          invoices.dentistRegistrationCouncil,
        );
      }
      if (from < 3) {
        // v3: BPE furcation (*) is a per-sextant flag beside the numeric code.
        await _addColumnIfMissing(m, perioExams, perioExams.bpeFurcation);
      }
      if (from < 4) {
        // v4: clinic-added drugs, the patient snapshot frozen on a
        // prescription, the plan binding of an estimate and the recorded
        // refusal of a written estimate.
        await _addColumnIfMissing(m, drugs, drugs.clinicId);
        await _addColumnIfMissing(
          m,
          prescriptions,
          prescriptions.patientSnapshot,
        );
        await _addColumnIfMissing(m, estimates, estimates.planVersion);
        await _addColumnIfMissing(m, estimates, estimates.planSnapshotHash);
        await _addColumnIfMissing(
          m,
          treatmentPlans,
          treatmentPlans.estimateDeclinedReason,
        );
        await migrateLegacyBpeFurcation();
      }
      if (from < 5) {
        // v5: per-table pull watermarks, device id and clinic link for the
        // Supabase sync engine.
        await m.createTable(syncStates);
      }
      if (from < 6) {
        // v6: the message provider and opt-in reason become real columns
        // (backfilled from the legacy variables stamps); the outbox gains a
        // hold state so a row the server rejects for good is quarantined
        // instead of retried forever.
        await _addColumnIfMissing(m, messageLogs, messageLogs.provider);
        await _addColumnIfMissing(m, messageLogs, messageLogs.optInReason);
        await migrateLegacyMessageLogStamps();
        await _addColumnIfMissing(m, syncOutbox, syncOutbox.status);
        await _addColumnIfMissing(m, syncOutbox, syncOutbox.serverStatusCode);
        await _addColumnIfMissing(m, syncOutbox, syncOutbox.blockedBy);
      }
      if (from < 7) {
        // v7: an estimate stores the plan it was issued from (title,
        // phases, lines, alternatives), so it reprints with the layout the
        // patient was given. Estimates issued before this have none.
        await _addColumnIfMissing(m, estimates, estimates.planSnapshot);
      }
      if (from < 8) {
        // v8: no new column. A build before v7 may have pulled estimates
        // that carry their plan with no column to keep it in. Forget how
        // far estimates were pulled (`SyncStateKeys.watermark`), so the
        // next sync fetches them again, plan included.
        await customStatement(
          'UPDATE sync_state SET value = NULL '
          "WHERE state_key = 'watermark.estimates'",
        );
      }
      if (from < 9) {
        // v9: an accepted plan records the estimate the patient signed.
        // Plans are fetched again, as estimates are in v8: an older build
        // may have pulled some that carry it.
        await _addColumnIfMissing(
          m,
          treatmentPlans,
          treatmentPlans.acceptedEstimateId,
        );
        await customStatement(
          'UPDATE sync_state SET value = NULL '
          "WHERE state_key = 'watermark.treatment_plans'",
        );
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      if (details.wasCreated) _log.info('schema created');
      await ensureIndexes();
      if (seedOnOpen) {
        final report = await Seeder(this).seedGlobal();
        if (report.anyInserted) {
          _log.info(
            'seeded ${report.catalogItemsInserted} catalogue items, '
            '${report.drugsInserted} drugs',
          );
        }
      }
    },
  );

  /// Creates every index the tables declare that the file does not have yet
  /// and returns their names. Run on each open rather than as a schema step:
  /// an index holds no data and an older build works with it unchanged, so
  /// it needs no version of its own and a trip through an older build cannot
  /// lose it.
  Future<List<String>> ensureIndexes() async {
    final rows = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'index'",
    ).get();
    final present = {for (final r in rows) r.read<String>('name')};
    final missing = [
      for (final index in allSchemaEntities.whereType<Index>())
        if (!present.contains(index.entityName)) index,
    ];
    for (final index in missing) {
      await createMigrator().createIndex(index);
    }
    if (missing.isNotEmpty) _log.info('${missing.length} indexes added');
    return [for (final index in missing) index.entityName];
  }
}
