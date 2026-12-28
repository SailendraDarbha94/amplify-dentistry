/// The local calendar day the app is on, kept in one place.
///
/// A page that shows "today" watches [localDayProvider] rather than reading
/// the clock when its data is first asked for. A phone keeps the app in
/// memory for days, and the app lock leaves it running behind the lock, so a
/// day worked out once is yesterday's by the next morning: the list still
/// shows yesterday's patients and today's production reads nothing.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// Local midnight at the start of the day the app is on.
class LocalDay extends Notifier<DateTime> {
  @override
  DateTime build() => _dayOf(ref.watch(clockProvider)());

  /// Reads the clock again and moves to its day when that is another one.
  /// Backwards too: the phone's clock or time zone may have been set.
  void check() {
    final day = _dayOf(ref.read(clockProvider)());
    if (day != state) state = day;
  }

  static DateTime _dayOf(DateTime now) {
    final local = now.toLocal();
    return DateTime(local.year, local.month, local.day);
  }
}

/// The day the app is on; whatever watches it is read again when the
/// calendar moves ([LocalDayWatcher]).
final NotifierProvider<LocalDay, DateTime> localDayProvider =
    NotifierProvider<LocalDay, DateTime>(LocalDay.new);

/// Local midnight on the first day of that day's month. It changes only when
/// the month does, so a month's read is not started again every midnight.
final Provider<DateTime> localMonthProvider = Provider<DateTime>((ref) {
  final day = ref.watch(localDayProvider);
  return DateTime(day.year, day.month);
});

/// How often [LocalDayWatcher] looks at the clock while the app is in front.
const Duration localDayCheckInterval = Duration(minutes: 1);

/// Keeps [localDayProvider] on the calendar. Wrap the app in this once,
/// above the router.
class LocalDayWatcher extends ConsumerStatefulWidget {
  /// Creates the watcher around [child].
  const LocalDayWatcher({super.key, required this.child});

  /// The app.
  final Widget child;

  @override
  ConsumerState<LocalDayWatcher> createState() => _LocalDayWatcherState();
}

class _LocalDayWatcherState extends ConsumerState<LocalDayWatcher> {
  AppLifecycleListener? _listener;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // No timer runs while the phone sleeps, so the day is also checked when
    // the app comes back to the front: that is how most mornings start.
    _listener = AppLifecycleListener(onResume: _check);
    _timer = Timer.periodic(localDayCheckInterval, (_) => _check());
  }

  void _check() {
    if (!mounted) return;
    ref.read(localDayProvider.notifier).check();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _listener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
