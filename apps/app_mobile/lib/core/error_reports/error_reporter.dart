/// Collects the app's errors as [ErrorReport]s, keeps them until they can
/// be sent, and sends them (README.md, "Error reports").
///
/// What goes into a report is decided in `error_scrub.dart`: class names,
/// result codes and stack frames, never a message. This file decides how
/// many reports there are: one per error and place while it waits (a repeat
/// only raises its count), at most [ErrorReporter.maxPending] waiting, and
/// at most [ErrorReporter.maxNewPerRun] new ones per launch, so an error
/// that happens on every frame costs one row and no battery.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'error_report.dart';
import 'error_report_store.dart';
import 'error_report_transport.dart';
import 'error_scrub.dart';

/// Errors that only say the phone had no connection when the app, which
/// works offline, tried the server and told the user so. They are not
/// reported when the app caught and logged them.
const Set<String> expectedOfflineErrors = {
  'SocketException',
  '_ClientSocketException',
  'ClientException',
  'HandshakeException',
  'TimeoutException',
  'AuthRetryableFetchException',
};

/// Collects, keeps and sends error reports. One per process, made by
/// `installErrorReporting`; `ErrorReporter.disabled` is what tests and
/// debug builds get.
class ErrorReporter {
  /// Creates a reporter for [environment]. With [enabled] false nothing is
  /// recorded, stored or sent.
  ErrorReporter({
    required this.environment,
    this.enabled = true,
    DateTime Function()? clock,
    String Function()? newId,
    this.maxPending = 30,
    this.maxNewPerRun = 60,
    this.keepFor = const Duration(days: 30),
    this.saveDelay = const Duration(seconds: 2),
    this.retryAfter = const Duration(minutes: 10),
  }) : _clock = clock ?? DateTime.now,
       _newId = newId ?? const Uuid().v4;

  /// A reporter that does nothing.
  factory ErrorReporter.disabled() => ErrorReporter(
    environment: const ErrorEnvironment(
      appVersion: '',
      platform: '',
      osVersion: '',
    ),
    enabled: false,
  );

  /// The build and system written on every report.
  final ErrorEnvironment environment;

  /// Whether anything is recorded at all.
  final bool enabled;

  /// Most reports kept waiting; beyond it the one not seen for longest goes.
  final int maxPending;

  /// Most new reports one launch makes; repeats of a waiting one still count.
  final int maxNewPerRun;

  /// A report not sent for this long is dropped.
  final Duration keepFor;

  /// How long a repeat waits before the file is written again.
  final Duration saveDelay;

  /// How long after a failed send the next one is tried without being asked.
  final Duration retryAfter;

  final DateTime Function() _clock;
  final String Function() _newId;

  final ValueNotifier<List<ErrorReport>> _pending = ValueNotifier(const []);
  ErrorReportStore? _store;
  ErrorReportTransport? _transport;
  Timer? _saveTimer;
  Future<void> _saving = Future<void>.value();
  Future<bool> _flushing = Future<bool>.value(true);
  DateTime? _notBefore;
  int _newThisRun = 0;
  bool _recording = false;

  /// The reports waiting to be sent, oldest first.
  ValueListenable<List<ErrorReport>> get pending => _pending;

  /// An error the Flutter framework caught (`FlutterError.onError`).
  void recordFlutter(FlutterErrorDetails details) {
    if (!enabled || details.silent) return;
    _record(
      ErrorKind.flutter,
      errorType: () => safeErrorType(details.exception),
      stack: () => safeStack(details.stack),
      code: () => safeErrorCode(details.exception),
      library: details.library,
    );
  }

  /// An error nobody caught (`PlatformDispatcher.onError`).
  void recordUncaught(Object error, StackTrace? stack) {
    if (!enabled) return;
    _record(
      ErrorKind.uncaught,
      errorType: () => safeErrorType(error),
      stack: () => safeStack(stack),
      code: () => safeErrorCode(error),
    );
  }

  /// An error the app caught and logged at error level. Of [message] only
  /// the error class it names is used, when no [error] was passed. Without
  /// a [stackTrace] the report shows where the log call is.
  void recordLogged({
    required String tag,
    required String message,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!enabled) return;
    // Taken here, not in a closure, so the frames are the caller's.
    final here = stackTrace == null ? StackTrace.current : null;
    _record(
      ErrorKind.logged,
      errorType: () => error != null
          ? safeErrorType(error)
          : errorTypeNamedIn(message) ?? loggedErrorType,
      stack: () {
        final given = safeStack(stackTrace);
        return given.isNotEmpty
            ? given
            : safeStack(here ?? StackTrace.current, dropOwnFrames: true);
      },
      code: () => safeErrorCode(error),
      tag: tag,
      skip: expectedOfflineErrors,
    );
  }

  /// Never throws and never reports its own failure: an error while
  /// recording an error is dropped.
  void _record(
    ErrorKind kind, {
    required String Function() errorType,
    required String Function() stack,
    required String? Function() code,
    String? library,
    String? tag,
    Set<String> skip = const {},
  }) {
    if (_recording) return;
    _recording = true;
    try {
      final type = errorType();
      if (skip.contains(type)) return;
      final now = _clock().toUtc();
      final report = ErrorReport.build(
        id: _newId(),
        kind: kind,
        errorType: type,
        stack: stack(),
        firstAt: now,
        environment: environment,
        code: code(),
        library: library,
        tag: tag,
      );
      final waiting = _pending.value;
      final at = waiting.indexWhere((r) => r.fingerprint == report.fingerprint);
      if (at >= 0) {
        _pending.value = [
          for (var i = 0; i < waiting.length; i++)
            i == at ? waiting[i].again(now) : waiting[i],
        ];
        _saveSoon();
        return;
      }
      if (_newThisRun >= maxNewPerRun) return;
      _newThisRun++;
      _pending.value = _capped([...waiting, report]);
      _saveNow();
      unawaited(flush());
    } on Object {
      // Dropped: see the method comment.
    } finally {
      _recording = false;
    }
  }

  /// At most [maxPending] reports: the ones not seen for longest go first.
  List<ErrorReport> _capped(List<ErrorReport> reports) {
    if (reports.length <= maxPending) return reports;
    final byLastSeen = [...reports]
      ..sort((a, b) => b.lastAt.compareTo(a.lastAt));
    final kept = byLastSeen.take(maxPending).toSet();
    return [
      for (final report in reports)
        if (kept.contains(report)) report,
    ];
  }

  /// Loads what earlier launches left in [store], joins it with what this
  /// launch recorded before the store folder was known, drops reports older
  /// than [keepFor], and keeps the result in [store] from now on.
  Future<void> attachStore(ErrorReportStore store) async {
    if (!enabled) return;
    List<ErrorReport> saved;
    try {
      saved = await store.read();
    } on Object {
      saved = const [];
    }
    final oldest = _clock().toUtc().subtract(keepFor);
    final merged = <ErrorReport>[
      for (final report in saved)
        if (!report.lastAt.isBefore(oldest)) report,
    ];
    for (final report in _pending.value) {
      if (!merged.any((r) => r.fingerprint == report.fingerprint)) {
        merged.add(report);
      }
    }
    _store = store;
    _pending.value = _capped(merged);
    _saveNow();
    await _saving;
    unawaited(flush());
  }

  /// Sets where reports are sent (null: nowhere) and tries a send.
  void connect(ErrorReportTransport? transport) {
    _transport = transport;
    if (transport != null) unawaited(flush(force: true));
  }

  /// Sends the waiting reports. True when none is left waiting. After a
  /// failed send the next unforced one waits [retryAfter]; [force] (the app
  /// came to the foreground, someone signed in) tries regardless. Sends run
  /// one after another: a call while one runs waits for it and then sends
  /// what that one did not take.
  Future<bool> flush({bool force = false}) {
    if (!enabled) return Future.value(false);
    return _flushing = _flushing.then(
      (_) => _flush(force),
      onError: (Object _) => _flush(force),
    );
  }

  Future<bool> _flush(bool force) async {
    final transport = _transport;
    final batch = _pending.value;
    if (batch.isEmpty) return true;
    if (transport == null || !transport.isReady) return false;
    final notBefore = _notBefore;
    if (!force && notBefore != null && _clock().isBefore(notBefore)) {
      return false;
    }
    bool sent;
    try {
      sent = await transport.send(batch);
    } on Object {
      sent = false;
    }
    if (!sent) {
      _notBefore = _clock().add(retryAfter);
      return false;
    }
    _notBefore = null;
    final gone = {for (final report in batch) report.id};
    _pending.value = [
      for (final report in _pending.value)
        if (!gone.contains(report.id)) report,
    ];
    _saveNow();
    return _pending.value.isEmpty;
  }

  void _saveSoon() {
    if (_store == null || _saveTimer != null) return;
    _saveTimer = Timer(saveDelay, _saveNow);
  }

  void _saveNow() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final store = _store;
    if (store == null) return;
    final snapshot = _pending.value;
    _saving = _saving.then((_) async {
      try {
        await store.write(snapshot);
      } on Object {
        // The reports stay in memory for this launch.
      }
    });
  }

  /// Completes when every change so far is in the store (for tests and for
  /// code about to stop the process).
  Future<void> settle() async {
    if (_saveTimer != null) _saveNow();
    await _saving;
    await _flushing;
    await _saving;
  }

  /// Stops the timer; the reporter records nothing useful afterwards.
  void dispose() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _pending.dispose();
  }
}
