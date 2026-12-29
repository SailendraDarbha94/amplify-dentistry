/// Which screens the export captures, and in what order they sit on the
/// board. A new route in the app is added here (and to the taps in
/// `figma/flow.js` if the flow map should show how it is reached).
library;

import '../../../../packages/data/test/helpers.dart' as fx;

/// A screen to capture: its section on the board, its id, its title and the
/// location to open.
typedef Screen = (String section, String id, String title, String path);

/// The demo patient's hub.
const String patientPath = '/patients/${fx.patientId}';

/// Every route of the working clinic, in board order.
List<Screen> workingClinicScreens() {
  const p = patientPath;
  return <Screen>[
    ('2 Today', 'today', 'Today', '/today'),
    ('2 Today', 'recall', 'Recall list', '/recall'),
    ('2 Today', 'money', 'Money', '/money'),
    ('2 Today', 'lab', 'Lab cases', '/lab'),
    ('2 Today', 'lab_case', 'Lab case', '/lab/case-1'),
    (
      '2 Today',
      'lab_new',
      'New lab case',
      '/lab/new?patientId=${fx.patientId}',
    ),
    ('3 Patients', 'patients', 'Patients', '/patients'),
    ('3 Patients', 'patient_new', 'New patient', '/patients/new'),
    ('3 Patients', 'patient_hub', 'Patient', p),
    ('3 Patients', 'patient_edit', 'Edit patient', '$p/edit'),
    ('4 Chart', 'chart', 'Odontogram', '$p/chart'),
    ('4 Chart', 'perio', 'Perio chart', '$p/chart/perio'),
    ('5 Notes and Rx', 'notes', 'Clinical notes', '$p/notes'),
    ('5 Notes and Rx', 'note_new', 'New note', '$p/notes/new'),
    ('5 Notes and Rx', 'note_detail', 'Note', '$p/notes/note-1'),
    ('5 Notes and Rx', 'note_history', 'Medical history', '$p/notes/history'),
    ('5 Notes and Rx', 'rx_list', 'Prescriptions', '$p/prescriptions'),
    ('5 Notes and Rx', 'rx_new', 'New prescription', '$p/prescriptions/new'),
    ('5 Notes and Rx', 'rx_detail', 'Prescription', '$p/prescriptions/rx-1'),
    ('6 Plan and consent', 'plans', 'Treatment plans', '$p/plan'),
    ('6 Plan and consent', 'plan_builder', 'Plan builder', '$p/plan/plan-1'),
    ('6 Plan and consent', 'consents', 'Consents', '$p/consent'),
    (
      '6 Plan and consent',
      'consent_new',
      'New consent',
      '$p/consent/new?procedureIds=proc-1',
    ),
    ('6 Plan and consent', 'consent_detail', 'Consent', '$p/consent/consent-1'),
    ('7 Billing', 'billing', 'Patient billing', '$p/billing'),
    ('7 Billing', 'invoice_new', 'New invoice', '$p/billing/invoice/new'),
    ('7 Billing', 'invoice_detail', 'Invoice', '$p/billing/invoice/inv-1'),
    ('8 Schedule', 'schedule', 'Schedule', '/schedule'),
    (
      '8 Schedule',
      'appointment_new',
      'New appointment',
      '/schedule/new?patientId=${fx.patientId}&at=2026-10-18T16:00',
    ),
    ('8 Schedule', 'appointment', 'Appointment', '/schedule/appt-2'),
    ('8 Schedule', 'reminders', 'Reminders', '/schedule/reminders'),
    ('9 More', 'more', 'More', '/more'),
    ('9 More', 'compliance', 'Sterilisation and licences', '/compliance'),
    ('9 More', 'export', 'Export', '/export'),
    ('9 More', 'data_ownership', 'Data ownership', '/export/data-ownership'),
    ('9 More', 'audit', 'Audit log', '/audit'),
    ('9 More', 'contact', 'Contact us', '/contact'),
    ('10 Settings', 'settings', 'Settings', '/settings'),
    ('10 Settings', 'settings_clinic', 'Clinic profile', '/settings/clinic'),
    ('10 Settings', 'settings_members', 'Members', '/settings/members'),
    ('10 Settings', 'settings_gst', 'GST rates', '/settings/gst'),
    ('10 Settings', 'settings_chairs', 'Chairs', '/settings/chairs'),
    ('10 Settings', 'settings_labs', 'Labs', '/settings/labs'),
    (
      '10 Settings',
      'settings_notation',
      'Tooth notation',
      '/settings/notation',
    ),
    ('10 Settings', 'settings_whatsapp', 'WhatsApp', '/settings/whatsapp'),
    (
      '10 Settings',
      'settings_account',
      'Account and sync',
      '/settings/account',
    ),
    ('10 Settings', 'settings_app_lock', 'App lock', '/settings/app-lock'),
    ('10 Settings', 'settings_about', 'About', '/settings/about'),
    (
      '10 Settings',
      'sync_repair',
      'Sync repair',
      '/settings/account/sync-repair',
    ),
    ('10 Settings', 'sign_in', 'Sign in', '/sign-in'),
  ];
}

/// dantAI opened from the Today page: after the scripted dictation that
/// names the patient, with the files offered for that name.
const Screen dantaiHomeScreen = (
  '2 Today',
  'dantai_home',
  'dantAI: whose file?',
  '/dantai',
);

/// The dantAI pages of a patient. They show a dictation, so the capture
/// runs a scripted one first (`dantai_demo.dart`): the dictation page is
/// captured with its questions open, the review after they are answered.
const List<Screen> dantaiScreens = [
  ('5 Notes and Rx', 'dantai', 'dantAI: dictation', '$patientPath/dantai'),
  (
    '5 Notes and Rx',
    'dantai_review',
    'dantAI: review draft',
    '$patientPath/dantai/review',
  ),
  ('10 Settings', 'settings_dantai', 'dantAI add-on', '/settings/dantai'),
];

/// The screens captured a second time in the dark theme: id, title, location.
const List<(String, String, String)> darkScreens = [
  ('dark_today', 'Today (dark)', '/today'),
  ('dark_patient_hub', 'Patient (dark)', patientPath),
  ('dark_chart', 'Odontogram (dark)', '$patientPath/chart?tooth=36'),
  ('dark_plan', 'Plan builder (dark)', '$patientPath/plan/plan-1'),
  ('dark_invoice', 'Invoice (dark)', '$patientPath/billing/invoice/inv-1'),
  ('dark_schedule', 'Schedule (dark)', '/schedule'),
];

/// A sheet, menu or dialog captured over its page: [page] is opened and the
/// widget keyed [tap] is tapped.
typedef OverlayShot = ({
  String section,
  String id,
  String title,
  String page,
  String tap,
  String? note,
});

/// The overlays worth designing, in board order.
List<OverlayShot> overlayShots() => const [
  (
    section: '3 Patients',
    id: 'patient_new_details',
    title: 'New patient: optional fields',
    page: '/patients/new',
    tap: 'patient-more-details',
    note: 'Every field of the form',
  ),
  (
    section: '4 Chart',
    id: 'chart_finding_sheet',
    title: 'Tooth sheet: finding',
    page: '$patientPath/chart?tooth=36',
    tap: 'chart-action-finding',
    note: 'Opened from a selected tooth',
  ),
  (
    section: '4 Chart',
    id: 'chart_procedure_sheet',
    title: 'Tooth sheet: procedure',
    page: '$patientPath/chart?tooth=36',
    tap: 'chart-action-procedure',
    note: 'Opened from a selected tooth',
  ),
  (
    section: '7 Billing',
    id: 'invoice_pay_sheet',
    title: 'Record payment (sheet)',
    page: '$patientPath/billing/invoice/inv-1',
    tap: 'invoice-pay',
    note: null,
  ),
  (
    section: '6 Plan and consent',
    id: 'plan_add_line_sheet',
    title: 'Add plan line (sheet)',
    page: '$patientPath/plan/plan-1',
    tap: 'plan-add-line',
    note: null,
  ),
  (
    section: '6 Plan and consent',
    id: 'plan_menu',
    title: 'Plan menu',
    page: '$patientPath/plan/plan-1',
    tap: 'plan-menu',
    note: null,
  ),
  (
    section: '8 Schedule',
    id: 'reminder_consent',
    title: 'Reminder consent (sheet)',
    page: '/schedule/reminders',
    tap: 'reminder-consent-ask-patient-2',
    note: 'A patient who was never asked',
  ),
  (
    section: '10 Settings',
    id: 'settings_gst_add_rate',
    title: 'Add GST rate (dialog)',
    page: '/settings/gst',
    tap: 'gst-add-goods',
    note: null,
  ),
];

/// [path] as its route pattern: the demo ids become their parameter names.
String routeOf(String path) =>
    Uri.parse(path).path
        .replaceAll(fx.patientId, ':id')
        .replaceAll('plan-1', ':planId')
        .replaceAll('consent-1', ':consentId')
        .replaceAll('note-1', ':noteId')
        .replaceAll('rx-1', ':rxId')
        .replaceAll('inv-1', ':invoiceId')
        .replaceAll('case-1', ':caseId')
        .replaceAll('appt-2', ':appointmentId');
