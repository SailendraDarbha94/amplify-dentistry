import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:collection/collection.dart';
import 'package:drift/drift.dart';

import '../../db/app_database.dart';
import '../../db/converters.dart';
import '../actor_context.dart';
import '../export_repository.dart';
import 'audited_writer.dart';

/// Drift implementation of [ExportRepository].
class DriftExportRepository extends DatabaseAccessor<AppDatabase>
    with AuditedWriter
    implements ExportRepository {
  /// Creates the repository over [db].
  DriftExportRepository(super.db);

  AppDatabase get _db => attachedDatabase;

  Future<List<R>> _rows<T extends Table, R>(
    TableInfo<T, R> table,
    Expression<bool> Function(T) where,
  ) => (select(table)..where(where)).get();

  /// The rows of [table] that belong to [patientIds], by patient, in the
  /// order they were saved.
  Future<Map<String, List<R>>> _byPatient<T extends Table, R>(
    TableInfo<T, R> table,
    List<String> patientIds,
    Expression<String> Function(T) patientId,
    String? Function(R) patientOf, {
    Expression<bool> Function(T)? also,
  }) async {
    final rows =
        await (select(table)
              ..where((t) {
                final own = patientId(t).isIn(patientIds);
                return also == null ? own : own & also(t);
              })
              ..orderBy([(_) => OrderingTerm.asc(table.rowId)]))
            .get();
    return groupBy(rows, (r) => patientOf(r)!);
  }

  /// One bundle per patient, in the order of [patients]. Each table is read
  /// once for all of them, so the caller decides how many to hold at a time.
  Future<List<PatientExportBundle>> _bundles(
    List<Patient> patients,
    DateTime now,
  ) async {
    final ids = [for (final p in patients) p.id];
    final appointments = await _byPatient(
      _db.appointments,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final visits = await _byPatient(
      _db.visits,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final toothStates = await _byPatient(
      _db.toothStateRecords,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final findings = await _byPatient(
      _db.findings,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final procedures = await _byPatient(
      _db.procedures,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final treatmentPlans = await _byPatient(
      _db.treatmentPlans,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final planLines = await _byPatient(
      _db.treatmentPlanLines,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
      also: (t) => t.removedAt.isNull(),
    );
    final estimates = await _byPatient(
      _db.estimates,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final consents = await _byPatient(
      _db.consentRecords,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final dataConsents = await _byPatient(
      _db.dataConsents,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final clinicalNotes = await _byPatient(
      _db.clinicalNotes,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final medicalHistories = await _byPatient(
      _db.medicalHistories,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final perioExams = await _byPatient(
      _db.perioExams,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final prescriptions = await _byPatient(
      _db.prescriptions,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final images = await _byPatient(
      _db.imageRecords,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final labCases = await _byPatient(
      _db.labCases,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final implants = await _byPatient(
      _db.implantRecords,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final invoices = await _byPatient(
      _db.invoices,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final payments = await _byPatient(
      _db.payments,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final adjustments = await _byPatient(
      _db.adjustments,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final ledgerEntries = await _byPatient(
      _db.ledgerEntries,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final recalls = await _byPatient(
      _db.recalls,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    final messageLogs = await _byPatient(
      _db.messageLogs,
      ids,
      (t) => t.patientId,
      (e) => e.patientId,
    );
    return [
      for (final p in patients)
        PatientExportBundle(
          exportedAt: now,
          patient: p,
          appointments: appointments[p.id] ?? const [],
          visits: visits[p.id] ?? const [],
          toothStates: toothStates[p.id] ?? const [],
          findings: findings[p.id] ?? const [],
          procedures: procedures[p.id] ?? const [],
          treatmentPlans: treatmentPlans[p.id] ?? const [],
          planLines: planLines[p.id] ?? const [],
          estimates: estimates[p.id] ?? const [],
          consents: consents[p.id] ?? const [],
          dataConsents: dataConsents[p.id] ?? const [],
          clinicalNotes: clinicalNotes[p.id] ?? const [],
          medicalHistories: medicalHistories[p.id] ?? const [],
          perioExams: perioExams[p.id] ?? const [],
          prescriptions: prescriptions[p.id] ?? const [],
          images: images[p.id] ?? const [],
          labCases: labCases[p.id] ?? const [],
          implants: implants[p.id] ?? const [],
          invoices: invoices[p.id] ?? const [],
          payments: payments[p.id] ?? const [],
          adjustments: adjustments[p.id] ?? const [],
          ledgerEntries: ledgerEntries[p.id] ?? const [],
          recalls: recalls[p.id] ?? const [],
          messageLogs: messageLogs[p.id] ?? const [],
        ),
    ];
  }

  @override
  Future<PatientExportBundle> exportPatient(
    ActorContext ctx,
    String patientId,
  ) => transaction(() async {
    final patient = await (select(
      _db.patients,
    )..where((t) => t.id.equals(patientId))).getSingleOrNull();
    if (patient == null) throw StateError('Patient $patientId not found');
    checkTenant(ctx, patient.clinicId, 'patient.clinicId');
    final bundle = (await _bundles([patient], nowUtc())).single;
    await recordAccess(
      ctx: ctx,
      action: AuditAction.export,
      entityType: 'Patient',
      entityId: patientId,
    );
    return bundle;
  });

  /// Patients read and written at a time by [writeClinic].
  static const int patientsAtATime = 50;

  /// Audit events read and written at a time by [writeClinic].
  static const int eventsAtATime = 500;

  @override
  Future<ClinicExportCounts> writeClinic(
    ActorContext ctx,
    Future<void> Function(String text) write,
  ) => transaction(() async {
    final clinicId = ctx.clinicId;
    final clinic = await (select(
      _db.clinics,
    )..where((t) => t.id.equals(clinicId))).getSingleOrNull();
    if (clinic == null) throw StateError('Clinic $clinicId not found');
    final now = nowUtc();

    /// `"key":[` ... `]`, one record a line, from [pages] of records.
    Future<int> list(String key, Stream<List<Object?>> pages) async {
      await write(',\n${jsonEncode(key)}:[');
      var count = 0;
      await for (final page in pages) {
        final text = StringBuffer();
        for (final record in page) {
          text.write(count++ == 0 ? '\n' : ',\n');
          text.write(jsonEncode(record));
        }
        await write('$text');
      }
      await write(']');
      return count;
    }

    Stream<List<Object?>> all<T extends Table, R>(
      TableInfo<T, R> table,
      Expression<String> Function(T) owner,
      Object? Function(R) toJson,
    ) async* {
      final rows = await _rows(table, (t) => owner(t).equals(clinicId));
      yield rows.map(toJson).toList();
    }

    await write('{"exportedAt":${jsonEncode(dateToJson(now))}');
    await write(',\n"clinic":${jsonEncode(clinic.toJson())}');
    await list('chairs', all(_db.chairs, (t) => t.clinicId, (e) => e.toJson()));
    await list(
      'members',
      all(_db.clinicMembers, (t) => t.clinicId, (e) => e.toJson()),
    );
    final settings = await _rows(
      _db.settings,
      (t) => t.clinicId.equals(clinicId),
    );
    await write(
      ',\n"settings":'
      '${jsonEncode({for (final s in settings) s.settingKey: s.valueJson})}',
    );
    await list(
      'catalogItems',
      all(_db.catalogItems, (t) => t.clinicId, (e) => e.toJson()),
    );
    await list('labs', all(_db.labs, (t) => t.clinicId, (e) => e.toJson()));
    final patients = await list('patients', _patientPages(ctx, now));
    await list(
      'sterilisationCycles',
      all(_db.sterilisationCycles, (t) => t.clinicId, (e) => e.toJson()),
    );
    await list(
      'licences',
      all(_db.licences, (t) => t.clinicId, (e) => e.toJson()),
    );
    final events = await list('auditEvents', _eventPages(clinicId));
    await write('}\n');
    await recordAccess(
      ctx: ctx,
      action: AuditAction.export,
      entityType: 'Clinic',
      entityId: clinicId,
    );
    return (patients: patients, auditEvents: events);
  });

  /// Every patient's bundle as JSON, a page at a time, each recorded as
  /// exported.
  Stream<List<Object?>> _patientPages(ActorContext ctx, DateTime now) async* {
    final patients =
        await (select(_db.patients)
              ..where((t) => t.clinicId.equals(ctx.clinicId))
              ..orderBy([(t) => OrderingTerm.asc(t.patientNumber)]))
            .get();
    for (final page in patients.slices(patientsAtATime)) {
      final bundles = await _bundles(page, now);
      for (final p in page) {
        await recordAccess(
          ctx: ctx,
          action: AuditAction.export,
          entityType: 'Patient',
          entityId: p.id,
        );
      }
      yield [for (final b in bundles) b.toJson()];
    }
  }

  /// The clinic's audit log as JSON, oldest write first, a page at a time.
  Stream<List<Object?>> _eventPages(String clinicId) async* {
    final t = _db.auditEvents;
    var last = 0;
    while (true) {
      final rows =
          await (select(t).addColumns([t.rowId])
                ..where(
                  t.clinicId.equals(clinicId) & t.rowId.isBiggerThanValue(last),
                )
                ..orderBy([OrderingTerm.asc(t.rowId)])
                ..limit(eventsAtATime))
              .get();
      if (rows.isEmpty) return;
      last = rows.last.read(t.rowId)!;
      yield [for (final r in rows) r.readTable(t).toJson()];
    }
  }

  @override
  Future<ClinicExportBundle> exportClinic(ActorContext ctx) => transaction(
    () async {
      final clinicId = ctx.clinicId;
      final clinic = await (select(
        _db.clinics,
      )..where((t) => t.id.equals(clinicId))).getSingleOrNull();
      if (clinic == null) throw StateError('Clinic $clinicId not found');
      final now = nowUtc();
      final patients =
          await (select(_db.patients)
                ..where((t) => t.clinicId.equals(clinicId))
                ..orderBy([(t) => OrderingTerm.asc(t.patientNumber)]))
              .get();
      final bundles = <PatientExportBundle>[];
      for (final p in patients) {
        bundles.add(await exportPatient(ctx, p.id));
      }
      final settings = await (select(
        _db.settings,
      )..where((t) => t.clinicId.equals(clinicId))).get();
      final bundle = ClinicExportBundle(
        exportedAt: now,
        clinic: clinic,
        chairs: await _rows(_db.chairs, (t) => t.clinicId.equals(clinicId)),
        members: await _rows(
          _db.clinicMembers,
          (t) => t.clinicId.equals(clinicId),
        ),
        settings: {for (final s in settings) s.settingKey: s.valueJson},
        catalogItems: await _rows(
          _db.catalogItems,
          (t) => t.clinicId.equals(clinicId),
        ),
        labs: await _rows(_db.labs, (t) => t.clinicId.equals(clinicId)),
        patients: bundles,
        sterilisationCycles: await _rows(
          _db.sterilisationCycles,
          (t) => t.clinicId.equals(clinicId),
        ),
        licences: await _rows(_db.licences, (t) => t.clinicId.equals(clinicId)),
        auditEvents: await _rows(
          _db.auditEvents,
          (t) => t.clinicId.equals(clinicId),
        ),
      );
      await recordAccess(
        ctx: ctx,
        action: AuditAction.export,
        entityType: 'Clinic',
        entityId: clinicId,
      );
      return bundle;
    },
  );

  @override
  Future<AccountsExportBundle> exportAccounts(
    ActorContext ctx, {
    required DateTime from,
    required DateTime to,
  }) => transaction(() async {
    final clinicId = ctx.clinicId;
    final start = encodeIsoUtc(from);
    final end = encodeIsoUtc(to);

    Future<List<LedgerEntry>> postings(
      LedgerEntryType type,
      Expression<bool> Function($LedgerEntriesTable) also,
    ) =>
        (select(_db.ledgerEntries)
              ..where(
                (t) =>
                    t.clinicId.equals(clinicId) &
                    t.entryType.equalsValue(type) &
                    also(t),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.occurredAt)]))
            .get();
    Future<Map<String, Invoice>> invoices(Iterable<String> ids) async => {
      for (final i in await _rows(
        _db.invoices,
        (t) => t.clinicId.equals(clinicId) & t.id.isIn(ids.toSet()),
      ))
        i.id: i,
    };

    final raised =
        await (select(_db.invoices)
              ..where(
                (t) =>
                    t.clinicId.equals(clinicId) &
                    t.issuedAt.isBiggerOrEqualValue(start) &
                    t.issuedAt.isSmallerThanValue(end) &
                    t.status.equalsValue(InvoiceStatus.draft).not(),
              )
              ..orderBy([
                (t) => OrderingTerm.asc(t.issuedAt),
                (t) => OrderingTerm.asc(t.number),
              ]))
            .get();
    // A voided bill only counts if it had been charged: voiding a draft
    // leaves the same status.
    final voidedIds = [
      for (final i in raised)
        if (i.status == InvoiceStatus.voided) i.id,
    ];
    final charged = {
      for (final e in await postings(
        LedgerEntryType.charge,
        (t) => t.referenceId.isIn(voidedIds),
      ))
        e.referenceId,
    };
    // Cancelling posts an adjustment that points at the bill; every other
    // adjustment points at its own row.
    final adjusted = await postings(
      LedgerEntryType.adjustment,
      (t) =>
          t.occurredAt.isBiggerOrEqualValue(start) &
          t.occurredAt.isSmallerThanValue(end),
    );
    final cancelled = await invoices(adjusted.map((e) => e.referenceId));
    final payments =
        await (select(_db.payments)
              ..where(
                (t) =>
                    t.clinicId.equals(clinicId) &
                    t.receivedAt.isBiggerOrEqualValue(start) &
                    t.receivedAt.isSmallerThanValue(end),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.receivedAt)]))
            .get();
    final settled = await invoices(payments.map((p) => p.invoiceId).nonNulls);
    final patients = await _rows(
      _db.patients,
      (t) => t.id.isIn({
        for (final i in raised) i.patientId,
        for (final i in cancelled.values) i.patientId,
        for (final p in payments) p.patientId,
      }),
    );
    final lastDay = to.subtract(const Duration(microseconds: 1));
    await recordAccess(
      ctx: ctx,
      action: AuditAction.export,
      entityType: 'Clinic',
      entityId: clinicId,
      reason:
          'Bills and payments for the accountant, '
          '${_day(from)} to ${_day(lastDay)}',
    );
    return AccountsExportBundle(
      issued: [
        for (final i in raised)
          if (i.status != InvoiceStatus.voided || charged.contains(i.id)) i,
      ],
      cancelled: [
        for (final e in adjusted)
          if (cancelled[e.referenceId] case final invoice?)
            (invoice: invoice, at: e.occurredAt),
      ],
      payments: payments,
      patientNumbers: {for (final p in patients) p.id: p.patientNumber},
      invoiceNumbers: {for (final i in settled.values) i.id: i.number},
    );
  });

  static String _day(DateTime at) =>
      at.toLocal().toIso8601String().substring(0, 10);
}
