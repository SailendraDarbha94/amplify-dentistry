/// Error reporting for the running app: every error the framework catches,
/// every error nobody catches and every error the app logs becomes an
/// `ErrorReport`, which waits in the store folder and is sent to the
/// clinic's Supabase project once someone is signed in and the phone is
/// online (README.md, "Error reports").
///
/// `main` calls, in this order: [installErrorReporting] before anything can
/// fail, `installLogging(onError: reporter.recordLogged)`,
/// [ErrorReporter.attachStore] once the store folder is known, and
/// [sendErrorReportsThrough] once the Supabase client exists.
///
/// Not covered: a crash below Dart (the process killed for memory, a native
/// plugin crashing, an ANR). Those never reach these handlers.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, SupabaseClient;

import 'error_report.dart';
import 'error_report_transport.dart';
import 'error_reporter.dart';

export 'error_report.dart' show ErrorEnvironment, ErrorKind, ErrorReport;
export 'error_report_store.dart'
    show ErrorReportStore, FileErrorReportStore, MemoryErrorReportStore;
export 'error_report_transport.dart'
    show ErrorReportTransport, SupabaseErrorReportTransport;
export 'error_reporter.dart' show ErrorReporter;

/// The app's reporter. `main` overrides it with the installed one; tests
/// and anything built without `main` get one that does nothing.
final Provider<ErrorReporter> errorReporterProvider = Provider<ErrorReporter>(
  (ref) => ErrorReporter.disabled(),
);

/// Whether this build reports errors: every build but a debug one, whose
/// errors are the developer's own and are already on the console.
const bool errorReportingEnabled = !kDebugMode;

/// Routes the framework's and the platform's error handlers to [reporter]
/// (by default a new one for this build) and returns it. The handlers that
/// were installed before still run, so an error is printed as before. Also
/// tries a send whenever the app returns to the foreground.
ErrorReporter installErrorReporting({ErrorReporter? reporter}) {
  final errors =
      reporter ??
      ErrorReporter(
        environment: ErrorEnvironment.current(),
        enabled: errorReportingEnabled,
      );
  final flutterBefore = FlutterError.onError;
  FlutterError.onError = (details) {
    errors.recordFlutter(details);
    flutterBefore?.call(details);
  };
  final platformBefore = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    errors.recordUncaught(error, stack);
    // False leaves the error to the engine, which prints it.
    return platformBefore?.call(error, stack) ?? false;
  };
  if (errors.enabled) {
    AppLifecycleListener(onResume: () => unawaited(errors.flush(force: true)));
  }
  return errors;
}

/// Sends [reporter]'s reports through [client] from now on: at once when an
/// account is already signed in, and again whenever one signs in.
StreamSubscription<Object?> sendErrorReportsThrough(
  ErrorReporter reporter,
  SupabaseClient client,
) {
  reporter.connect(SupabaseErrorReportTransport(client));
  return client.auth.onAuthStateChange.listen(
    (state) {
      if (state.event == AuthChangeEvent.signedIn ||
          state.event == AuthChangeEvent.initialSession) {
        unawaited(reporter.flush(force: true));
      }
    },
    // A failed token refresh arrives here as an error; it is the session's
    // business (cloud_auth.dart), not a report's.
    onError: (Object _) {},
  );
}
