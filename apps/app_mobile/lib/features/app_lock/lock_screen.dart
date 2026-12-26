/// What covers the app while it is locked: the PIN pad, the fingerprint or
/// face button, and the way back in after a forgotten PIN.
///
/// It is drawn above the app's navigator (`app_lock_gate.dart`), so it uses
/// no dialog, sheet, tooltip or text field, and no `Scaffold`: a snack bar
/// meant for the page underneath must not appear on the lock screen.
library;

import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_lock_controller.dart';
import 'app_lock_strings.dart';
import 'phone_auth.dart';
import 'pin_entry.dart';

/// Key of the lock screen.
const ValueKey<String> lockScreenKey = ValueKey('app-lock-screen');

/// The lock screen.
class LockScreen extends ConsumerStatefulWidget {
  /// Creates the lock screen.
  const LockScreen({super.key = lockScreenKey});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  AppLifecycleListener? _lifecycle;

  /// The fingerprint or face prompt opens by itself once per lock; after
  /// that only the button opens it, so cancelling it leaves the PIN pad.
  bool _askedBiometric = false;
  bool _forgot = false;
  bool _pinLost = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _askBiometricOnce);
    WidgetsBinding.instance.addPostFrameCallback((_) => _askBiometricOnce());
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  void _askBiometricOnce() {
    if (!mounted || _askedBiometric) return;
    // The phone only shows its prompt over an app in front.
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    _askedBiometric = true;
    if (ref.read(appLockProvider).settings.biometric) _askBiometric();
  }

  Future<void> _askBiometric() async {
    final result = await ref
        .read(appLockProvider.notifier)
        .unlockWithBiometric();
    if (!mounted) return;
    setState(() {
      _message = result == PhoneAuthResult.unavailable
          ? AppLockStrings.biometricUnavailable
          : null;
    });
  }

  Future<void> _confirmScreenLock() async {
    final result = await ref.read(appLockProvider.notifier).confirmScreenLock();
    if (!mounted) return;
    setState(() {
      _message = switch (result) {
        PhoneAuthResult.passed || PhoneAuthResult.notPassed => null,
        PhoneAuthResult.notSetUp => AppLockStrings.noScreenLock,
        PhoneAuthResult.unavailable => AppLockStrings.screenLockUnavailable,
      };
    });
  }

  Future<String?> _reset(String pin) async {
    try {
      await ref.read(appLockProvider.notifier).resetPin(pin);
      return null;
    } on DeviceVaultException {
      return AppLockStrings.pinNotSaved;
    } on StateError {
      // The app was out of sight in between; the phone is asked again.
      return null;
    }
  }

  void _show({required bool forgot, bool pinLost = false}) => setState(() {
    _forgot = forgot;
    _pinLost = pinLost;
    _message = null;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lock = ref.watch(appLockProvider);
    final Widget body;
    if (lock.resetAllowed) {
      body = PinChooser(
        key: const ValueKey('lock-new-pin'),
        title: AppLockStrings.chooseNewPin,
        onChosen: _reset,
      );
    } else if (_forgot) {
      body = _resetPanel(theme);
    } else {
      body = _pinPanel(lock);
    }
    return Material(
      color: theme.colorScheme.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: AppSpacing.screenPadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 40,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    context.strings.appName,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  body,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pinPanel(AppLockState lock) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      PinCheckEntry(
        key: const ValueKey('lock-pin'),
        title: AppLockStrings.enterPin,
        check: ref.read(appLockProvider.notifier).unlockWithPin,
        onPinLost: () => _show(forgot: true, pinLost: true),
      ),
      if (_message != null) ...[
        const SizedBox(height: AppSpacing.sm),
        Text(_message!, textAlign: TextAlign.center),
      ],
      const SizedBox(height: AppSpacing.sm),
      if (lock.settings.biometric)
        SizedBox(
          height: AppSpacing.bigButtonHeight,
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const ValueKey('lock-biometric'),
            onPressed: _askBiometric,
            icon: const Icon(Icons.fingerprint),
            label: const Text(AppLockStrings.useBiometric),
          ),
        ),
      SizedBox(
        height: AppSpacing.minTapTarget,
        child: TextButton(
          key: const ValueKey('lock-forgot'),
          onPressed: () => _show(forgot: true),
          child: const Text(AppLockStrings.forgotPin),
        ),
      ),
    ],
  );

  Widget _resetPanel(ThemeData theme) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(AppLockStrings.resetTitle, style: theme.textTheme.titleLarge),
      const SizedBox(height: AppSpacing.md),
      Text(
        _pinLost ? AppLockStrings.pinLost : AppLockStrings.resetBody,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: AppSpacing.xl),
      SizedBox(
        height: AppSpacing.bigButtonHeight,
        width: double.infinity,
        child: FilledButton.icon(
          key: const ValueKey('lock-reset'),
          onPressed: _confirmScreenLock,
          icon: const Icon(Icons.phonelink_lock_outlined),
          label: const Text(AppLockStrings.resetAction),
        ),
      ),
      if (_message != null) ...[
        const SizedBox(height: AppSpacing.md),
        Text(
          _message!,
          key: const ValueKey('lock-reset-message'),
          style: TextStyle(color: theme.colorScheme.error),
          textAlign: TextAlign.center,
        ),
      ],
      if (!_pinLost)
        SizedBox(
          height: AppSpacing.minTapTarget,
          child: TextButton(
            key: const ValueKey('lock-reset-back'),
            onPressed: () => _show(forgot: false),
            child: const Text(AppLockStrings.back),
          ),
        ),
    ],
  );
}
