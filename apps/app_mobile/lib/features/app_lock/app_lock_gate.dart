/// Puts the lock screen over the whole app while it is locked.
///
/// The gate sits in `MaterialApp.builder`, above the navigator, so it covers
/// every page, dialog and sheet, and locking changes no route. The app
/// underneath stays mounted exactly as it was: a half-filled form, a draft
/// under review and a dictation with the microphone on are all still there
/// after the PIN. While locked it is not drawn, cannot be touched, takes no
/// keyboard focus and is hidden from screen readers; its timers and streams
/// keep running.
///
/// Back must not reach the app underneath either. Android reports it in two
/// ways. The button (and the gesture on older versions) asks the binding's
/// observers in turn, and the gate, asked first, says "handled" while
/// locked. The gesture of newer versions is followed by each page itself
/// when pages use Flutter's default `PredictiveBackPageTransitionsBuilder`,
/// and a page pops on it without asking anyone, also while it is not drawn.
/// So under the gate pages use `FadeForwardsPageTransitionsBuilder`, the
/// same transition without the gesture preview: the gesture then arrives as
/// an ordinary back press, which the gate can refuse.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_lock_controller.dart';
import 'lock_screen.dart';

/// Wrap the navigator in this once: `MaterialApp.router(builder: ...)`.
class AppLockGate extends ConsumerStatefulWidget {
  /// Creates the gate around the app's navigator, [child].
  const AppLockGate({super.key, required this.child});

  /// The app.
  final Widget? child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  /// Keeps the app's state when the widgets around it change.
  final GlobalKey _appKey = GlobalKey(debugLabel: 'app under the lock');

  @override
  void initState() {
    super.initState();
    // Before the router below adds its own observer, so that this one is
    // asked first about the back button.
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _locked => ref.read(appLockProvider).locked;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final lock = ref.read(appLockProvider.notifier);
    switch (state) {
      // `inactive` alone is a system dialog over the app (a permission, the
      // fingerprint prompt, the notification shade): not away.
      case AppLifecycleState.inactive:
      case AppLifecycleState.resumed:
        lock.appShown();
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        lock.appHidden();
    }
  }

  /// Back does nothing while locked: it must not pop a page of the app
  /// underneath (see the library comment).
  @override
  Future<bool> didPopRoute() async => _locked;

  /// [theme] with Android pages that do not follow the back gesture on
  /// their own.
  static ThemeData _backThroughTheGate(ThemeData theme) => theme.copyWith(
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...theme.pageTransitionsTheme.builders,
        TargetPlatform.android: const FadeForwardsPageTransitionsBuilder(),
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final locked = ref.watch(appLockProvider.select((s) => s.locked));
    // The same widgets around the app whether locked or not, so that
    // locking never rebuilds it from scratch.
    return Stack(
      fit: StackFit.expand,
      children: [
        Theme(
          data: _backThroughTheGate(Theme.of(context)),
          child: TickerMode(
            enabled: !locked,
            // Taking the focus away also puts the keyboard of a field
            // underneath away.
            child: ExcludeFocus(
              excluding: locked,
              child: Offstage(
                offstage: locked,
                child: KeyedSubtree(
                  key: _appKey,
                  child: widget.child ?? const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
        if (locked) const LockScreen(),
      ],
    );
  }
}
