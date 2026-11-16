/// Frees a patient number that the server has given to another patient
/// (packages/data/README.md, "Numbering").
///
/// The server's `patients_clinic_patient_number_uniq` decides who owns a
/// number. A pulled patient whose number a different local patient holds
/// means the local one never reached the server with that number: two
/// phones minted it while offline (a shared device code, a phone on an
/// older build, a clinic hit before the numbering fix), and the server
/// refused the second push. Inserting the pulled row as it is would break
/// the local unique index, roll the page back and stop every later pull of
/// the clinic. So the local patient first gets a fresh number under this
/// phone's rules, as an audited update queued for the server, and what the
/// server refused or held back with it is queued again.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../db/tables_clinic.dart';
import '../repositories/actor_context.dart';
import '../repositories/drift/audited_writer.dart';
import '../repositories/drift/settings_access.dart';
import 'outbox_repository.dart';
import 'sync_state_repository.dart';

/// Renumbers the local patient that holds a pulled patient's number.
class PatientNumberRepair extends DatabaseAccessor<AppDatabase>
    with AuditedWriter, SettingsAccess {
  /// Creates the repair; [retryHeld] re-queues a held outbox entry and
  /// everything held with it (`SyncRepairService.retry`).
  PatientNumberRepair(
    super.db, {
    required this.syncState,
    required this.outbox,
    required this.retryHeld,
  });

  static const Logger _log = Logger('PatientNumberRepair');

  /// Supplies this device's id for the renumbering actor.
  final SyncStateRepository syncState;

  /// Outbox, searched for the renumbered row's held entries.
  final OutboxRepository outbox;

  /// Re-queues the held entry with the given id and its chain.
  final Future<int> Function(String entryId) retryHeld;

  /// Called with a pulled `patients` row (SQL column names) before it is
  /// written locally. When another local patient of the clinic holds its
  /// number, gives that patient a fresh number above the local rows and
  /// [alsoTaken] (the rest of the pulled page, so one renumber clears it)
  /// and returns its id; returns null when the number is free.
  ///
  /// A local patient with changes the server has not accepted (pending or
  /// held) is renumbered through the audited writer, queued for the server,
  /// and its held chain is re-queued. One without (the server accepted it
  /// under another number since, or the user discarded its change) is
  /// renumbered on this phone only, with a local audit event, so a
  /// discarded record is never sent.
  Future<String?> freeNumber(
    Map<String, Object?> pulled, {
    Iterable<String> alsoTaken = const [],
  }) => writeTransaction(() async {
    final clinicId = '${pulled['clinic_id']}';
    final number = '${pulled['patient_number']}';
    final pulledId = '${pulled['id']}';
    final holder =
        await (select(attachedDatabase.patients)..where(
              (t) =>
                  t.clinicId.equals(clinicId) &
                  t.patientNumber.equals(number) &
                  t.id.equals(pulledId).not(),
            ))
            .getSingleOrNull();
    if (holder == null) return null;
    final ctx = ActorContext(
      clinicId: clinicId,
      actorId: 'system',
      deviceId: await syncState.ensureDeviceId(),
    );
    final after = holder.copyWith(
      patientNumber: await mintPatientNumber(ctx, alsoTaken: alsoTaken),
    );
    final reason =
        'Patient number ${holder.patientNumber} belongs to another patient '
        'on the server; renumbered ${after.patientNumber}';
    final unacked = await outbox.unackedForRow('patients', holder.id);
    if (unacked.isEmpty) {
      await (update(attachedDatabase.patients)
            ..where((t) => t.id.equals(holder.id)))
          .write(PatientsCompanion(patientNumber: Value(after.patientNumber)));
      await into(attachedDatabase.auditEvents).insert(
        AuditEvent(
          id: newId(),
          clinicId: clinicId,
          actorId: ctx.actorId,
          action: AuditAction.update,
          entityType: 'Patient',
          entityId: holder.id,
          before: holder.toJson(),
          after: after.toJson(),
          reason: reason,
          deviceId: ctx.deviceId,
          occurredAt: nowUtc(),
        ).toInsertable(),
      );
      _log.warning(
        'renumbered a local-only patient whose number the server holds',
      );
      return holder.id;
    }
    await audited<Patient>(
      ctx: ctx,
      table: attachedDatabase.patients,
      entityType: 'Patient',
      entityId: holder.id,
      before: holder,
      after: after,
      insertable: after.toInsertable(),
      toJson: (p) => p.toJson(),
      reason: reason,
    );
    for (final e in unacked) {
      if (e.status != OutboxStatus.pending) {
        await retryHeld(e.id);
        break;
      }
    }
    _log.warning('renumbered a local patient whose number the server holds');
    return holder.id;
  });
}
