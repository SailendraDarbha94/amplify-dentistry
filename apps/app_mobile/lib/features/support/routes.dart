import 'package:go_router/go_router.dart';

import 'contact_page.dart';

/// The contact page. It sits outside the tabs and outside the first-run
/// gate (`sessionRedirect`), so a clinic that cannot sign in or finish
/// onboarding can still reach the app's maker.
const String contactLocation = '/contact';

/// The contact page's route.
final List<RouteBase> supportRoutes = [
  GoRoute(
    path: contactLocation,
    builder: (context, state) => const ContactPage(),
  ),
];
