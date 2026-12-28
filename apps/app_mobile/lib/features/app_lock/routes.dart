import 'package:go_router/go_router.dart';

import 'app_lock_page.dart';
import 'app_lock_pin_page.dart';

export 'app_lock_pin_page.dart' show AppLockPinMode;

/// Settings > App lock.
const String appLockLocation = '/settings/app-lock';

/// The PIN page for [mode].
String appLockPinLocation(AppLockPinMode mode) =>
    '$appLockLocation/pin/${mode.name}';

/// The app lock's settings page and its PIN page. The lock screen itself is
/// no route: it covers the navigator (`app_lock_gate.dart`).
final List<RouteBase> appLockRoutes = [
  GoRoute(
    path: appLockLocation,
    builder: (context, state) => const AppLockPage(),
  ),
  GoRoute(
    path: '$appLockLocation/pin/:mode',
    builder: (context, state) => AppLockPinPage(
      mode: AppLockPinMode.values.firstWhere(
        (m) => m.name == state.pathParameters['mode'],
        orElse: () => AppLockPinMode.on,
      ),
    ),
  ),
];
