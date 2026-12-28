import 'package:ampdent_core/ampdent_core.dart';
import 'package:drift/drift.dart';

import '../../db/app_database.dart';
import '../../db/converters.dart';

/// Accepted plans with the lines still open on them, and the procedures
/// those lines point at.
typedef AcceptedWork = ({
  List<TreatmentPlan> plans,
  List<TreatmentPlanLine> lines,
  List<ProcedureRecord> procedures,
});

/// Live clinic-wide reads behind the dashboard numbers and the follow-up
/// list; the repositories are patient-scoped. Read-only: every write goes
/// through a repository.
///
/// Each stream runs again after every write to its tables, so each asks SQL
/// for the rows its number needs. Loading a whole table to filter it in Dart
/// is quick on a new phone and takes seconds after a few years of records.
class ClinicOverview {
  /// Reads from [db].
  const ClinicOverview(this.db);

  /// Local store.
  final AppDatabase db;

  /// Procedures of [clinicId] completed in `[from, to)`.
  Stream<List<ProcedureRecord>> watchCompletedProcedures(
    String clinicId, {
    required DateTime from,
    required DateTime to,
  }) =>
      (db.select(db.procedures)..where(
            (t) =>
                t.clinicId.equals(clinicId) &
                t.status.equalsValue(ProcedureStatus.completed) &
                t.completedAt.isBiggerOrEqualValue(encodeIsoUtc(from)) &
                t.completedAt.isSmallerThanValue(encodeIsoUtc(to)),
          ))
          .watch();

  /// Payments and refunds of [clinicId] received in `[from, to)`.
  Stream<List<Payment>> watchPayments(
    String clinicId, {
    required DateTime from,
    required DateTime to,
  }) =>
      (db.select(db.payments)..where(
            (t) =>
                t.clinicId.equals(clinicId) &
                t.receivedAt.isBiggerOrEqualValue(encodeIsoUtc(from)) &
                t.receivedAt.isSmallerThanValue(encodeIsoUtc(to)),
          ))
          .watch();

  /// The [AcceptedWork] of [clinicId], in one query, plans in the order they
  /// were saved. Removed lines, alternatives and lines whose procedure has
  /// started, is completed or was deleted are left out, and so is a plan
  /// with no line left: over the years that is nearly all of them.
  Stream<AcceptedWork> watchAcceptedWork(String clinicId) {
    final plans = db.treatmentPlans;
    final lines = db.treatmentPlanLines;
    final procedures = db.procedures;
    final query =
        db.select(plans).join([
            innerJoin(lines, lines.planId.equalsExp(plans.id)),
            leftOuterJoin(
              procedures,
              procedures.id.equalsExp(lines.procedureId),
            ),
          ])
          ..where(
            plans.clinicId.equals(clinicId) &
                plans.status.equalsValue(TreatmentPlanStatus.accepted) &
                lines.removedAt.isNull() &
                lines.isAlternative.equals(false) &
                (procedures.id.isNull() |
                    procedures.status.isNotInValues(const [
                      ProcedureStatus.inProgress,
                      ProcedureStatus.completed,
                      ProcedureStatus.deleted,
                    ])),
          )
          ..orderBy([
            OrderingTerm.asc(plans.rowId),
            OrderingTerm.asc(lines.phaseIndex),
            OrderingTerm.asc(lines.sequence),
          ]);
    return query.watch().map((rows) {
      final byId = <String, TreatmentPlan>{};
      final open = <TreatmentPlanLine>[];
      final work = <ProcedureRecord>[];
      for (final row in rows) {
        final line = row.readTable(lines);
        open.add(line);
        byId.putIfAbsent(line.planId, () => row.readTable(plans));
        final procedure = row.readTableOrNull(procedures);
        if (procedure != null) work.add(procedure);
      }
      return (plans: byId.values.toList(), lines: open, procedures: work);
    });
  }

  /// Procedures of [clinicId] that are in progress, or whose code begins
  /// with one of [codePrefixes]; deleted ones never.
  Stream<List<ProcedureRecord>> watchFollowUpProcedures(
    String clinicId, {
    required List<String> codePrefixes,
  }) =>
      (db.select(db.procedures)..where(
            (t) =>
                t.clinicId.equals(clinicId) &
                t.status.equalsValue(ProcedureStatus.deleted).not() &
                Expression.or([
                  t.status.equalsValue(ProcedureStatus.inProgress),
                  for (final prefix in codePrefixes) t.code.like('$prefix%'),
                ]),
          ))
          .watch();
}
