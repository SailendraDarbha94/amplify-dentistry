import 'dart:async';

import 'package:ampdent_mobile/core/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Builds its child with the time, again every minute and when the app comes
/// back to the front, so "in 5 min" never stands still. Only what is inside
/// is rebuilt, not the page around it.
class MinuteTicker extends ConsumerStatefulWidget {
  /// Creates the ticker.
  const MinuteTicker({super.key, required this.builder});

  /// Builds the child for a moment.
  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  ConsumerState<MinuteTicker> createState() => _MinuteTickerState();
}

class _MinuteTickerState extends ConsumerState<MinuteTicker> {
  Timer? _timer;
  AppLifecycleListener? _listener;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _tick());
    // No timer runs while the phone sleeps.
    _listener = AppLifecycleListener(onResume: _tick);
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    _listener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, ref.watch(clockProvider)().toLocal());
}
