import 'package:ampdent_core/ampdent_core.dart';

import 'actor_context.dart';

/// Every record of one patient, as JSON-ready lists. Section names are in
/// [PatientExportBundle.sectionKeys] and match the keys of [toJson].
class PatientExportBundle {
  /// Creates a bundle.
  const PatientExportBundle({
    required this.exportedAt,
    required this.patient,
    required this.appointments,
    required this.visits,
    required this.toothStates,
    required this.findings,
    required this.procedures,
    required this.treatmentPlans,
    required this.planLines,
    required this.estimates,
    required this.consents,
    required this.dataConsents,
    required this.clinicalNotes,
    required this.medicalHistories,
    required this.perioExams,
    required this.prescriptions,
    required this.images,
    required this.labCases,
    required this.implants,
    required this.invoices,
    required this.payments,
    required this.adjustments,
    required this.ledgerEntries,
    required this.recalls,
    required this.messageLogs,
  });

  /// Export time.
  final DateTime exportedAt;

  /// The patient.
  final Patient patient;

  /// Appointments.
  final List<Appointment> appointments;

  /// Visits.
  final List<Visit> visits;

  /// Tooth-state history.
  final List<ToothStateRecord> toothStates;

  /// Findings.
  final List<Finding> findings;

  /// Procedures.
  final List<ProcedureRecord> procedures;

  /// Treatment plans.
  final List<TreatmentPlan> treatmentPlans;

  /// Plan lines.
  final List<TreatmentPlanLine> planLines;

  /// Estimates.
  final List<Estimate> estimates;

  /// Procedure consents.
  final List<ConsentRecord> consents;

  /// Data consents.
  final List<DataConsent> dataConsents;

  /// Clinical notes (all versions).
  final List<ClinicalNote> clinicalNotes;

  /// Medical histories.
  final List<MedicalHistory> medicalHistories;

  /// Perio exams.
  final List<PerioExam> perioExams;

  /// Prescriptions.
  final List<Prescription> prescriptions;

  /// Images.
  final List<ImageRecord> images;

  /// Lab cases.
  final List<LabCase> labCases;

  /// Implants.
  final List<ImplantRecord> implants;

  /// Invoices.
  final List<Invoice> invoices;

  /// Payments.
  final List<Payment> payments;

  /// Adjustments.
  final List<Adjustment> adjustments;

  /// Ledger entries.
  final List<LedgerEntry> ledgerEntries;

  /// Recalls.
  final List<Recall> recalls;

  /// Message log.
  final List<MessageLog> messageLogs;

  /// Section keys present in [toJson], in order.
  static const List<String> sectionKeys = [
    'patient',
    'appointments',
    'visits',
    'toothStates',
    'findings',
    'procedures',
    'treatmentPlans',
    'planLines',
    'estimates',
    'consents',
    'dataConsents',
    'clinicalNotes',
    'medicalHistories',
    'perioExams',
    'prescriptions',
    'images',
    'labCases',
    'implants',
    'invoices',
    'payments',
    'adjustments',
    'ledgerEntries',
    'recalls',
    'messageLogs',
  ];

  /// JSON form (dates ISO-8601, money as `{paise}`).
  Map<String, Object?> toJson() => {
    'exportedAt': dateToJson(exportedAt),
    'patient': patient.toJson(),
    'appointments': appointments.map((e) => e.toJson()).toList(),
    'visits': visits.map((e) => e.toJson()).toList(),
    'toothStates': toothStates.map((e) => e.toJson()).toList(),
    'findings': findings.map((e) => e.toJson()).toList(),
    'procedures': procedures.map((e) => e.toJson()).toList(),
    'treatmentPlans': treatmentPlans.map((e) => e.toJson()).toList(),
    'planLines': planLines.map((e) => e.toJson()).toList(),
    'estimates': estimates.map((e) => e.toJson()).toList(),
    'consents': consents.map((e) => e.toJson()).toList(),
    'dataConsents': dataConsents.map((e) => e.toJson()).toList(),
    'clinicalNotes': clinicalNotes.map((e) => e.toJson()).toList(),
    'medicalHistories': medicalHistories.map((e) => e.toJson()).toList(),
    'perioExams': perioExams.map((e) => e.toJson()).toList(),
    'prescriptions': prescriptions.map((e) => e.toJson()).toList(),
    'images': images.map((e) => e.toJson()).toList(),
    'labCases': labCases.map((e) => e.toJson()).toList(),
    'implants': implants.map((e) => e.toJson()).toList(),
    'invoices': invoices.map((e) => e.toJson()).toList(),
    'payments': payments.map((e) => e.toJson()).toList(),
    'adjustments': adjustments.map((e) => e.toJson()).toList(),
    'ledgerEntries': ledgerEntries.map((e) => e.toJson()).toList(),
    'recalls': recalls.map((e) => e.toJson()).toList(),
    'messageLogs': messageLogs.map((e) => e.toJson()).toList(),
  };
}

/// Everything belonging to one clinic: master data plus a
/// [PatientExportBundle] per patient and the clinic-level registers.
class ClinicExportBundle {
  /// Creates a bundle.
  const ClinicExportBundle({
    required this.exportedAt,
    required this.clinic,
    required this.chairs,
    required this.members,
    required this.settings,
    required this.catalogItems,
    required this.labs,
    required this.patients,
    required this.sterilisationCycles,
    required this.licences,
    required this.auditEvents,
  });

  /// Export time.
  final DateTime exportedAt;

  /// The clinic.
  final Clinic clinic;

  /// Chairs.
  final List<Chair> chairs;

  /// Members.
  final List<ClinicMember> members;

  /// Settings as key to raw JSON value.
  final Map<String, String> settings;

  /// Clinic-scoped catalogue items.
  final List<CatalogItem> catalogItems;

  /// Labs.
  final List<Lab> labs;

  /// One bundle per patient.
  final List<PatientExportBundle> patients;

  /// Sterilisation register.
  final List<SterilisationCycle> sterilisationCycles;

  /// Licences.
  final List<Licence> licences;

  /// Audit log.
  final List<AuditEvent> auditEvents;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'exportedAt': dateToJson(exportedAt),
    'clinic': clinic.toJson(),
    'chairs': chairs.map((e) => e.toJson()).toList(),
    'members': members.map((e) => e.toJson()).toList(),
    'settings': settings,
    'catalogItems': catalogItems.map((e) => e.toJson()).toList(),
    'labs': labs.map((e) => e.toJson()).toList(),
    'patients': patients.map((e) => e.toJson()).toList(),
    'sterilisationCycles': sterilisationCycles.map((e) => e.toJson()).toList(),
    'licences': licences.map((e) => e.toJson()).toList(),
    'auditEvents': auditEvents.map((e) => e.toJson()).toList(),
  };
}

/// An issued bill that was cancelled, and when.
typedef CancelledInvoice = ({Invoice invoice, DateTime at});

/// The clinic's bills and payments over some days, for its accountant.
class AccountsExportBundle {
  /// Creates a bundle.
  const AccountsExportBundle({
    required this.issued,
    required this.cancelled,
    required this.payments,
    required this.patientNumbers,
    required this.invoiceNumbers,
  });

  /// Bills issued in the span, oldest first. One that was cancelled since is
  /// still here: the cancellation stands on its own day in [cancelled], and
  /// leaves the month it was issued in as it was handed over.
  final List<Invoice> issued;

  /// Bills cancelled in the span, whenever they were issued, oldest first.
  final List<CancelledInvoice> cancelled;

  /// Payments and refunds received in the span, oldest first.
  final List<Payment> payments;

  /// Patient number by patient id, for every patient above.
  final Map<String, String> patientNumbers;

  /// Bill number by invoice id, for every bill that [payments] settle.
  final Map<String, String> invoiceNumbers;

  /// Whether nothing happened in the span.
  bool get isEmpty => issued.isEmpty && cancelled.isEmpty && payments.isEmpty;
}

/// How much [ExportRepository.writeClinic] wrote.
typedef ClinicExportCounts = ({int patients, int auditEvents});

/// Record export (DPDP access requests, patient transfer, backup). Every
/// export is itself audited.
abstract class ExportRepository {
  /// All records for one patient.
  Future<PatientExportBundle> exportPatient(ActorContext ctx, String patientId);

  /// Everything for the actor's clinic, held in memory: for a small clinic
  /// or a test. The app writes its file with [writeClinic].
  Future<ClinicExportBundle> exportClinic(ActorContext ctx);

  /// Everything for the actor's clinic as one JSON document, the content of
  /// `exportClinic(ctx).toJson()`, handed to [write] in pieces as it is read.
  /// [write] is awaited, so only one piece is in memory at a time: a clinic
  /// with years of records does not fit in a phone's memory whole.
  Future<ClinicExportCounts> writeClinic(
    ActorContext ctx,
    Future<void> Function(String text) write,
  );

  /// The clinic's bills, cancellations and payments in `[from, to)`. Drafts
  /// are left out, and so are drafts that were voided before they were
  /// issued: neither was ever charged.
  Future<AccountsExportBundle> exportAccounts(
    ActorContext ctx, {
    required DateTime from,
    required DateTime to,
  });
}
