import 'package:go_router/go_router.dart';

import 'import/patient_import_page.dart';
import 'patient_detail_page.dart';
import 'patient_form_page.dart';
import 'patient_list_page.dart';

/// Patient list, add/edit form, old patients and detail. `/patients/new` and
/// `/patients/import` are listed before `/patients/:id` so the literal
/// segment wins.
final List<RouteBase> patientsRoutes = [
  GoRoute(
    path: '/patients',
    builder: (context, state) => const PatientListPage(),
  ),
  GoRoute(
    path: '/patients/new',
    builder: (context, state) => switch (state.extra) {
      final NewPatientRequest request => PatientForm(
        initial: request.initial,
        returnSaved: true,
      ),
      _ => const PatientFormPage(),
    },
  ),
  GoRoute(
    path: '/patients/import',
    builder: (context, state) => const PatientImportPage(),
  ),
  GoRoute(
    path: '/patients/:id',
    builder: (context, state) =>
        PatientDetailPage(patientId: state.pathParameters['id']!),
  ),
  GoRoute(
    path: '/patients/:id/edit',
    builder: (context, state) =>
        PatientFormPage(patientId: state.pathParameters['id']!),
  ),
];
