import 'package:go_router/go_router.dart';

import 'money_page.dart';

/// The clinic's takings and dues.
final List<RouteBase> moneyRoutes = [
  GoRoute(path: '/money', builder: (context, state) => const MoneyPage()),
];
