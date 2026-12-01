import 'package:go_router/go_router.dart';

import 'dantai_page.dart';
import 'dantai_review_page.dart';
import 'dantai_settings_page.dart';

/// dantAI routes under a patient: the dictation page and the review of its
/// draft.
final List<RouteBase> dantaiRoutes = [
  GoRoute(
    path: '/patients/:id/dantai',
    builder: (context, state) =>
        DantaiPage(patientId: state.pathParameters['id']!),
  ),
  GoRoute(
    path: '/patients/:id/dantai/review',
    builder: (context, state) =>
        DantaiReviewPage(patientId: state.pathParameters['id']!),
  ),
];

/// dantAI from the home screen: a dictation whose patient is chosen after
/// the name has been said. Mounted with the Today routes.
final List<RouteBase> dantaiHomeRoutes = [
  GoRoute(
    path: '/dantai',
    builder: (context, state) => const DantaiPage(patientId: null),
  ),
];

/// The add-on's settings page (status and this month's use), mounted with
/// the other settings routes.
final List<RouteBase> dantaiSettingsRoutes = [
  GoRoute(
    path: '/settings/dantai',
    builder: (context, state) => const DantaiSettingsPage(),
  ),
];
