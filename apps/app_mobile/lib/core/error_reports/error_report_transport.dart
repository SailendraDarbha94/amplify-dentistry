/// How error reports leave the phone. The reporter knows only this
/// interface, so the destination can change (the clinic's own Supabase
/// project today) without touching what is captured or how it is scrubbed.
library;

import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import 'error_report.dart';

const Logger _log = Logger('error-reports');

/// Sends reports to where the app's maker reads them.
abstract class ErrorReportTransport {
  /// Whether a send can be tried now.
  bool get isReady;

  /// Sends [reports]. True when the other side has them, so the phone can
  /// forget them; false when they must be tried again later. Never throws.
  Future<bool> send(List<ErrorReport> reports);
}

/// Sends reports to the Supabase project the app syncs with, through the
/// `report_app_errors` function (supabase/migrations/0019), under the
/// signed-in account. Nothing is sent while nobody is signed in. The server
/// keeps one row per report id, so a batch sent twice is stored once.
class SupabaseErrorReportTransport implements ErrorReportTransport {
  /// Creates a transport over [_client].
  SupabaseErrorReportTransport(
    this._client, {
    this.timeout = const Duration(seconds: 20),
  });

  /// The server function's name.
  static const String function = 'report_app_errors';

  final SupabaseClient _client;

  /// How long one send may take.
  final Duration timeout;

  @override
  bool get isReady => _client.auth.currentSession != null;

  /// A failure (offline, signed out, a server without the function yet) is
  /// logged as a warning, never as an error: an error would be reported.
  @override
  Future<bool> send(List<ErrorReport> reports) async {
    if (!isReady) return false;
    try {
      await _client
          .rpc<Object?>(
            function,
            params: {
              'p_reports': [for (final report in reports) report.toJson()],
            },
          )
          .timeout(timeout);
      return true;
    } on Object catch (e) {
      _log.warning('${reports.length} reports not sent (${e.runtimeType})');
      return false;
    }
  }
}
