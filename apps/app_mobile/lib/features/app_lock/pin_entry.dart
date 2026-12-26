/// The PIN pads: [PinEntry] takes four digits on the large keypad (no system
/// keyboard, so it also works on the lock screen, which sits above the
/// navigator), [PinCheckEntry] checks them and says why not, and
/// [PinChooser] has a new PIN entered twice.
library;

import 'dart:async';

import 'package:ampdent_mobile/core/providers.dart' show clockProvider;
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_lock_controller.dart';
import 'app_lock_settings.dart';
import 'app_lock_strings.dart';
import 'pin_code.dart';

/// Key of the line under the dots that says what went wrong.
const ValueKey<String> pinMessageKey = ValueKey('pin-message');

/// A title, four dots and the keypad. Calls [onCompleted] with the PIN once
/// the fourth digit is in, then clears the dots.
class PinEntry extends StatefulWidget {
  /// Creates the entry.
  const PinEntry({
    super.key,
    required this.title,
    required this.onCompleted,
    this.message,
    this.enabled = true,
  });

  /// What is being asked for.
  final String title;

  /// What went wrong, under the dots.
  final String? message;

  /// Whether digits are taken (false while a wait runs).
  final bool enabled;

  /// Receives the four digits.
  final FutureOr<void> Function(String pin) onCompleted;

  @override
  State<PinEntry> createState() => _PinEntryState();
}

class _PinEntryState extends State<PinEntry> {
  String _digits = '';
  bool _busy = false;

  Future<void> _add(String digit) async {
    if (!widget.enabled || _busy || _digits.length >= pinLength) return;
    setState(() => _digits += digit);
    if (_digits.length < pinLength) return;
    _busy = true;
    try {
      await widget.onCompleted(_digits);
    } finally {
      _busy = false;
      if (mounted) setState(() => _digits = '');
    }
  }

  void _backspace() {
    if (_busy || _digits.isEmpty) return;
    setState(() => _digits = _digits.substring(0, _digits.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final message = widget.message;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.title,
          style: theme.textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.lg),
        Semantics(
          label: '${_digits.length} of $pinLength digits entered',
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < pinLength; i++)
                Container(
                  key: ValueKey('pin-dot-$i'),
                  width: 16,
                  height: 16,
                  margin: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _digits.length ? scheme.primary : null,
                    border: Border.all(color: scheme.outline, width: 1.5),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        // Room for two lines, so the keypad does not jump when one appears.
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: message == null
              ? null
              : Text(
                  message,
                  key: pinMessageKey,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.error,
                  ),
                  textAlign: TextAlign.center,
                ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Opacity(
          opacity: widget.enabled ? 1 : 0.4,
          child: NumberPad(
            onDigit: _add,
            onBackspace: _backspace,
            showDone: false,
          ),
        ),
      ],
    );
  }
}

/// A [PinEntry] whose digits are checked by [check] (one of the
/// controller's PIN checks). It shows a wrong PIN, counts a wait down with
/// the keypad off, and reports a PIN this phone has lost to [onPinLost].
class PinCheckEntry extends ConsumerStatefulWidget {
  /// Creates the entry.
  const PinCheckEntry({
    super.key,
    required this.title,
    required this.check,
    this.onPinLost,
  });

  /// What is being asked for.
  final String title;

  /// Checks the PIN and acts on a right one.
  final Future<PinCheck> Function(String pin) check;

  /// Called when the phone no longer holds the PIN's check value.
  final VoidCallback? onPinLost;

  @override
  ConsumerState<PinCheckEntry> createState() => _PinCheckEntryState();
}

class _PinCheckEntryState extends ConsumerState<PinCheckEntry> {
  String? _message;
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// Rebuilds every second while a wait runs, and once more when it ends.
  void _followWait(DateTime? retryAt) {
    if (retryAt == null) {
      _tick?.cancel();
      _tick = null;
      return;
    }
    _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _submit(String pin) async {
    final result = await widget.check(pin);
    if (!mounted) return;
    final failed = ref.read(appLockProvider).settings.failedAttempts;
    setState(() {
      _message = switch (result) {
        PinCheck.right || PinCheck.mustWait || PinCheck.pinLost => null,
        PinCheck.wrong => AppLockStrings.wrongPin(freeWrongPins + 1 - failed),
        PinCheck.unavailable => AppLockStrings.pinNotChecked,
      };
    });
    if (result == PinCheck.pinLost) widget.onPinLost?.call();
  }

  @override
  Widget build(BuildContext context) {
    // The wrong tries are part of the state, so a new one rebuilds this.
    ref.watch(appLockProvider.select((s) => s.settings));
    final retryAt = ref.read(appLockProvider.notifier).retryAt();
    _followWait(retryAt);
    return PinEntry(
      title: widget.title,
      enabled: retryAt == null,
      message: retryAt == null
          ? _message
          : AppLockStrings.tryAgainIn(
              retryAt.difference(ref.read(clockProvider)()),
            ),
      onCompleted: _submit,
    );
  }
}

/// Has a new PIN entered twice and hands it to [onChosen] when both match
/// and it is not one of the easy ones ([pinProblem]).
class PinChooser extends StatefulWidget {
  /// Creates the chooser.
  const PinChooser({super.key, required this.title, required this.onChosen});

  /// What is asked for first; the second entry asks to enter it again.
  final String title;

  /// Stores the PIN; returns what to show when that failed, else null.
  final Future<String?> Function(String pin) onChosen;

  @override
  State<PinChooser> createState() => _PinChooserState();
}

class _PinChooserState extends State<PinChooser> {
  String? _first;
  String? _message;

  Future<void> _entered(String pin) async {
    final first = _first;
    if (first == null) {
      final problem = pinProblem(pin);
      setState(() {
        _first = problem == null ? pin : null;
        _message = problem == null ? null : AppLockStrings.problem(problem);
      });
      return;
    }
    final message = pin == first
        ? await widget.onChosen(pin)
        : AppLockStrings.pinsDiffer;
    if (!mounted || message == null) return;
    setState(() {
      _first = null;
      _message = message;
    });
  }

  @override
  Widget build(BuildContext context) => PinEntry(
    title: _first == null ? widget.title : AppLockStrings.repeatPin,
    message: _message,
    onCompleted: _entered,
  );
}
