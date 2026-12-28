import 'package:ampdent_core/ampdent_core.dart';

import 'actor_context.dart';

/// Patients of a clinic. Rows are never deleted; `isActive` hides them.
abstract class PatientRepository {
  /// Stream of patients, newest first, optionally filtered by [query]
  /// (name, phone or patient number, case-insensitive substring).
  Stream<List<Patient>> watchAll(
    String clinicId, {
    String? query,
    bool includeInactive = false,
  });

  /// Patient by id.
  Future<Patient?> getById(String id);

  /// Stream of one patient.
  Stream<Patient?> watchById(String id);

  /// Stream of the given patients (any order), for lists that resolve ids.
  Stream<List<Patient>> watchByIds(Iterable<String> ids);

  /// Creates or updates a patient (audited). A patient without a patient
  /// number is given the next one (README.md, "Numbering").
  Future<Patient> upsert(ActorContext ctx, Patient patient);

  /// Adds [patients] from a clinic's old records, all of them or none. What
  /// one still owed goes on their account as an adjustment with
  /// [duesReason], in the same transaction, so a patient is never saved
  /// without it.
  Future<void> addOldPatients(
    ActorContext ctx,
    List<OldPatient> patients, {
    required String duesReason,
  });

  /// Searches active patients by name, phone or patient number.
  Future<List<Patient>> search(String clinicId, String query, {int limit = 50});

  /// Every patient of the clinic, inactive ones too, for checking a whole
  /// list against them.
  Future<List<Patient>> everyone(String clinicId);

  /// Active patients with exactly this phone (or alternate phone).
  Future<List<Patient>> findByPhone(String clinicId, String phone);

  /// Patients whose guardian phone is exactly [phone] (family lookups).
  Future<List<Patient>> findByGuardianPhone(
    String clinicId,
    String phone, {
    bool includeInactive = false,
  });

  /// Stream of the most recently updated active patients, newest first.
  Stream<List<Patient>> watchRecent(String clinicId, {int limit = 20});

  /// Stream of the number of active patients.
  Stream<int> watchCount(String clinicId);

  /// Patient by clinic-local number.
  Future<Patient?> findByNumber(String clinicId, String patientNumber);

  /// Marks a patient inactive (soft delete, audited with [reason]).
  Future<Patient> deactivate(ActorContext ctx, String id, {String? reason});

  /// Number of active patients.
  Future<int> count(String clinicId);

  /// Id and name of every active patient, the most recently updated first.
  /// For matching a name on the device (a name said aloud against the
  /// files) without loading every patient record.
  Future<List<PatientName>> activeNames(String clinicId);
}

/// Id and display name of a patient.
typedef PatientName = ({String id, String name});

/// A patient from a clinic's old records and what they still owed (zero for
/// nothing).
typedef OldPatient = ({Patient patient, Money dues});
