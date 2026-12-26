import 'dart:async';

import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'app_lock_controller.dart';
import 'app_lock_settings.dart';
import 'app_lock_strings.dart';
import 'phone_auth.dart';
import 'routes.dart';

/// Whether this phone has a fingerprint or face to ask for, checked when the
/// settings page opens.
final FutureProvider<bool> phoneHasBiometricsProvider =
    FutureProvider.autoDispose<bool>(
      (ref) => ref.watch(phoneAuthProvider).hasBiometrics(),
    );

/// Whether this phone has a screen lock of its own, checked when the
/// settings page opens.
final FutureProvider<bool> phoneHasScreenLockProvider =
    FutureProvider.autoDispose<bool>(
      (ref) => ref.watch(phoneAuthProvider).hasScreenLock(),
    );

/// Settings > App lock: turn the lock on or off, change the PIN, allow a
/// fingerprint or face, choose how long away locks, lock now.
class AppLockPage extends ConsumerWidget {
  /// Creates the page.
  const AppLockPage({super.key});

  Future<void> _setBiometric(
    BuildContext context,
    WidgetRef ref,
    bool on,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await ref
        .read(appLockProvider.notifier)
        .setBiometric(on: on);
    if (result == PhoneAuthResult.passed) return;
    ref.invalidate(phoneHasBiometricsProvider);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result == PhoneAuthResult.notSetUp
              ? AppLockStrings.biometricNotSetUp
              : AppLockStrings.biometricNotConfirmed,
        ),
      ),
    );
  }

  /// Opens the PIN page that turns the lock on, on a phone that has a
  /// screen lock of its own.
  Future<void> _turnOn(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    if (await ref.read(appLockProvider.notifier).phoneHasScreenLock()) {
      unawaited(router.push(appLockPinLocation(AppLockPinMode.on)));
      return;
    }
    messenger.showSnackBar(
      const SnackBar(
        key: ValueKey('app-lock-needs-screen-lock'),
        content: Text(AppLockStrings.needsScreenLock),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lock = ref.watch(appLockProvider);
    return Scaffold(
      appBar: AppBar(title: const Text(AppLockStrings.name)),
      body: ListView(
        padding: const EdgeInsets.only(
          top: AppSpacing.sm,
          bottom: AppSpacing.xxl,
        ),
        children: lock.enabled ? _on(context, ref, lock) : _off(context, ref),
      ),
    );
  }

  List<Widget> _off(BuildContext context, WidgetRef ref) => [
    const _Note(AppLockStrings.intro),
    const _Note(AppLockStrings.forgotNote),
    Padding(
      padding: AppSpacing.screenPadding,
      child: SizedBox(
        height: AppSpacing.bigButtonHeight,
        child: FilledButton.icon(
          key: const ValueKey('app-lock-turn-on'),
          onPressed: () => _turnOn(context, ref),
          icon: const Icon(Icons.lock_outline),
          label: const Text(AppLockStrings.turnOn),
        ),
      ),
    ),
  ];

  List<Widget> _on(BuildContext context, WidgetRef ref, AppLockState lock) {
    final hasBiometrics = ref.watch(phoneHasBiometricsProvider).value ?? false;
    // Only a phone that answered "no" is warned about.
    final hasScreenLock = ref.watch(phoneHasScreenLockProvider).value ?? true;
    final settings = lock.settings;
    final controller = ref.read(appLockProvider.notifier);
    return [
      if (!hasScreenLock) const _Warning(AppLockStrings.noScreenLockNow),
      ListTile(
        key: const ValueKey('app-lock-change-pin'),
        leading: const Icon(Icons.pin_outlined),
        title: const Text(AppLockStrings.changePin),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push(appLockPinLocation(AppLockPinMode.change)),
      ),
      SwitchListTile(
        key: const ValueKey('app-lock-biometric'),
        secondary: const Icon(Icons.fingerprint),
        title: const Text(AppLockStrings.biometric),
        subtitle: Text(
          hasBiometrics || settings.biometric
              ? AppLockStrings.biometricHint
              : AppLockStrings.biometricNotSetUp,
        ),
        value: settings.biometric,
        // Turning it off is always possible; turning it on needs a
        // fingerprint or face on the phone.
        onChanged: hasBiometrics || settings.biometric
            ? (on) => _setBiometric(context, ref, on)
            : null,
      ),
      const Divider(),
      const Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          AppSpacing.sm,
          AppSpacing.gutter,
          0,
        ),
        child: Text(AppLockStrings.timeoutHeading),
      ),
      RadioGroup<AppLockTimeout>(
        groupValue: settings.timeout,
        onChanged: (timeout) {
          if (timeout != null) controller.setTimeout(timeout);
        },
        child: Column(
          children: [
            for (final timeout in AppLockTimeout.values)
              RadioListTile<AppLockTimeout>(
                key: ValueKey('app-lock-timeout-${timeout.name}'),
                value: timeout,
                title: Text(AppLockStrings.timeoutLabel(timeout)),
              ),
          ],
        ),
      ),
      const _Note(AppLockStrings.timeoutNote),
      const Divider(),
      ListTile(
        key: const ValueKey('app-lock-now'),
        leading: const Icon(Icons.lock_outline),
        title: const Text(AppLockStrings.lockNow),
        onTap: controller.lockNow,
      ),
      ListTile(
        key: const ValueKey('app-lock-turn-off'),
        leading: const Icon(Icons.lock_open_outlined),
        title: const Text(AppLockStrings.turnOff),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push(appLockPinLocation(AppLockPinMode.off)),
      ),
      const Divider(),
      const _Note(AppLockStrings.forgotNote),
      const _Note(AppLockStrings.dictationNote),
    ];
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Padding(
      key: const ValueKey('app-lock-warning'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.gutter,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.gutter,
      vertical: AppSpacing.sm,
    ),
    child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
  );
}
