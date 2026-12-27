import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter/foundation.dart';

/// Receives every log line of level error (`ErrorReporter.recordLogged`).
typedef LoggedErrorSink = void Function({
  required String tag,
  required String message,
  Object? error,
  StackTrace? stackTrace,
});

/// Installs the app-wide [Logger] sink. Debug builds print every level
/// through [debugPrint]; release builds keep warnings and errors only and
/// drop the rest. Error lines also go to [onError], the error reporter
/// (core/error_reports/error_reporting.dart), which keeps the class of the
/// error and where it happened and never the line's text.
void installLogging({LoggedErrorSink? onError}) {
  Logger.minimumLevel = kReleaseMode ? LogLevel.warning : LogLevel.debug;
  Logger.install((level, tag, message, {error, stackTrace}) {
    _consoleSink(level, tag, message, error: error, stackTrace: stackTrace);
    if (level == LogLevel.error) {
      onError?.call(
        tag: tag,
        message: message,
        error: error,
        stackTrace: stackTrace,
      );
    }
  });
}

void _consoleSink(
  LogLevel level,
  String tag,
  String message, {
  Object? error,
  StackTrace? stackTrace,
}) {
  final buffer = StringBuffer()
    ..write('[')
    ..write(level.name.toUpperCase())
    ..write('] ')
    ..write(tag)
    ..write(': ')
    ..write(message);
  if (error != null) buffer.write(' | $error');
  debugPrint(buffer.toString());
  if (stackTrace != null && level == LogLevel.error) {
    debugPrint(stackTrace.toString());
  }
}
