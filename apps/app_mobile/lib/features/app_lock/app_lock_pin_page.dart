import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'app_lock_controller.dart';
import 'app_lock_strings.dart';
import 'pin_entry.dart';

/// What the PIN page is opened for.
enum AppLockPinMode {
  /// Choose a PIN and turn the lock on.
  on,

  /// Enter the current PIN, then choose a new one.
  change,

  /// Enter the PIN to turn the lock off.
  off,
}

/// The PIN page behind Settings > App lock: it turns the lock on, changes
/// the PIN or turns the lock off, and goes back when that is done.
class AppLockPinPage extends ConsumerStatefulWidget {
  /// Creates the page for [mode].
  const AppLockPinPage({super.key, required this.mode});

  /// What the page does.
  final AppLockPinMode mode;

  @override
  ConsumerState<AppLockPinPage> createState() => _AppLockPinPageState();
}

class _AppLockPinPageState extends ConsumerState<AppLockPinPage> {
  /// What the page does, settled when it opens so that turning the lock on
  /// or off here does not change the page under the dentist's thumb.
  late final AppLockPinMode _mode;

  /// The current PIN, once entered right, while a new one is chosen.
  String? _current;
  String? _notice;

  AppLockController get _lock => ref.read(appLockProvider.notifier);

  @override
  void initState() {
    super.initState();
    // The address alone never decides: a lock that is on gets a new PIN
    // only after the current one, and a lock that is off has no PIN to ask
    // for.
    final enabled = ref.read(appLockProvider).enabled;
    _mode = switch (widget.mode) {
      _ when !enabled => AppLockPinMode.on,
      AppLockPinMode.on => AppLockPinMode.change,
      final mode => mode,
    };
  }

  void _done(String said) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(said)));
    context.pop();
  }

  /// The phone no longer holds the PIN's check value, so nothing entered
  /// here can be checked; the lock screen's reset sets a new one.
  void _pinLost() => setState(() => _notice = AppLockStrings.pinLostHere);

  Future<String?> _turnOn(String pin) async {
    try {
      if (!await _lock.turnOn(pin)) return AppLockStrings.needsScreenLock;
    } on DeviceVaultException {
      return AppLockStrings.pinNotSaved;
    }
    if (mounted) _done(AppLockStrings.turnedOn);
    return null;
  }

  Future<PinCheck> _turnOff(String pin) async {
    final result = await _lock.turnOff(pin);
    if (result == PinCheck.right && mounted) _done(AppLockStrings.turnedOff);
    return result;
  }

  Future<PinCheck> _checkCurrent(String pin) async {
    final result = await _lock.checkPin(pin);
    if (result == PinCheck.right && mounted) setState(() => _current = pin);
    return result;
  }

  Future<String?> _change(String pin) async {
    try {
      final result = await _lock.changePin(current: _current!, next: pin);
      if (result != PinCheck.right) return AppLockStrings.pinNotChecked;
    } on DeviceVaultException {
      return AppLockStrings.pinNotSaved;
    }
    if (mounted) _done(AppLockStrings.pinChanged);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final Widget entry = switch (_mode) {
      AppLockPinMode.on => PinChooser(
        key: const ValueKey('pin-choose'),
        title: AppLockStrings.choosePin,
        onChosen: _turnOn,
      ),
      AppLockPinMode.off => PinCheckEntry(
        key: const ValueKey('pin-current'),
        title: AppLockStrings.enterPinToTurnOff,
        check: _turnOff,
        onPinLost: _pinLost,
      ),
      AppLockPinMode.change when _current == null => PinCheckEntry(
        key: const ValueKey('pin-current'),
        title: AppLockStrings.enterCurrentPin,
        check: _checkCurrent,
        onPinLost: _pinLost,
      ),
      AppLockPinMode.change => PinChooser(
        key: const ValueKey('pin-choose'),
        title: AppLockStrings.chooseNewPin,
        onChosen: _change,
      ),
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(switch (_mode) {
          AppLockPinMode.on => AppLockStrings.turnOn,
          AppLockPinMode.change => AppLockStrings.changePin,
          AppLockPinMode.off => AppLockStrings.turnOff,
        }),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: AppSpacing.screenPadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_notice != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                      child: Text(
                        _notice!,
                        key: const ValueKey('pin-notice'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  entry,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
