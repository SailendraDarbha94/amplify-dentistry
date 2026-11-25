/// How a synced row is named for people: its domain entity type and a short
/// label (a name, a number, a date), never clinical text. Used by the
/// repair screen's `SyncProblem` and the rejected-row audit events.
library;

/// Domain entity name for a synced SQL table (`patients` -> `Patient`), as
/// used in `audit_events.entity_type`.
String entityTypeForTable(String table) =>
    _entityTypes[table] ??
    table
        .split('_')
        .map((p) => p.isEmpty ? p : '${p[0].toUpperCase()}${p.substring(1)}')
        .join();

const Map<String, String> _entityTypes = {
  'clinics': 'Clinic',
  'clinic_members': 'ClinicMember',
  'chairs': 'Chair',
  'settings': 'Setting',
  'catalog_items': 'CatalogItem',
  'drugs': 'Drug',
  'labs': 'Lab',
  'patients': 'Patient',
  'appointments': 'Appointment',
  'visits': 'Visit',
  'medical_histories': 'MedicalHistory',
  'clinical_notes': 'ClinicalNote',
  'treatment_plans': 'TreatmentPlan',
  'treatment_plan_lines': 'TreatmentPlanLine',
  'procedures': 'Procedure',
  'lab_cases': 'LabCase',
  'tooth_state_records': 'ToothStateRecord',
  'findings': 'Finding',
  'perio_exams': 'PerioExam',
  'estimates': 'Estimate',
  'consent_records': 'ConsentRecord',
  'data_consents': 'DataConsent',
  'image_records': 'ImageRecord',
  'implant_records': 'ImplantRecord',
  'invoices': 'Invoice',
  'payments': 'Payment',
  'adjustments': 'Adjustment',
  'ledger_entries': 'LedgerEntry',
  'prescriptions': 'Prescription',
  'recalls': 'Recall',
  'message_logs': 'MessageLog',
  'sterilisation_cycles': 'SterilisationCycle',
  'licences': 'Licence',
  'audit_events': 'AuditEvent',
};

/// A short label for a local [row] of [table]: a person's name, a document
/// number, a date, the setting key; never free text or a clinical value.
/// Falls back to the row id.
String entityLabelFor(String table, Map<String, Object?>? row, String rowId) {
  if (row == null) return rowId;
  String? s(String column) {
    final v = row[column];
    return v == null || '$v'.isEmpty ? null : '$v';
  }

  final label = switch (table) {
    'patients' =>
      [
            s('first_name'),
            s('last_name'),
          ].whereType<String>().join(' ').trim().ifEmpty(null) ??
          s('patient_number'),
    'clinics' => s('name'),
    'clinic_members' => s('display_name'),
    'chairs' => s('name'),
    'labs' => s('name'),
    'settings' => s('setting_key'),
    'catalog_items' => s('name') ?? s('code'),
    'drugs' => s('generic_name'),
    'appointments' => s('starts_at'),
    'visits' => s('started_at') ?? s('visit_date'),
    'invoices' => s('number'),
    'estimates' => s('number') ?? s('version'),
    'payments' => s('receipt_number') ?? s('paid_at'),
    'prescriptions' => s('issued_at'),
    'procedures' => s('catalog_code') ?? s('name'),
    'treatment_plans' => s('title') ?? s('version'),
    'recalls' => s('due_at') ?? s('recall_type'),
    'lab_cases' => s('case_number') ?? s('sent_at'),
    'sterilisation_cycles' => s('cycle_number'),
    'licences' => s('identifier'),
    'message_logs' => s('template_code'),
    'audit_events' => s('entity_type'),
    _ => null,
  };
  return label ?? rowId;
}

extension on String {
  String? ifEmpty(String? fallback) => isEmpty ? fallback : this;
}
