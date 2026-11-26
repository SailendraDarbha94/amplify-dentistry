import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthUser;

/// [DantaiBackend] over the two Edge Functions, `dantai-transcribe` and
/// `dantai-draft`. They hold the keys of the speech and language services
/// and check the caller against the clinic; the phone sends its Supabase
/// session and nothing else by way of credentials.
class SupabaseDantaiBackend implements DantaiBackend {
  /// Creates the backend.
  const SupabaseDantaiBackend(this.client);

  static const Logger _log = Logger('dantai');

  /// Supabase client (Edge Functions only).
  final SupabaseClient client;

  @override
  Future<Transcription> transcribe(SpeechClip clip) async {
    final data = await _invoke(
      'dantai-transcribe',
      body: clip.wav,
      headers: {
        'Content-Type': 'audio/wav',
        'x-dantai-clinic': clip.clinicId,
        'x-dantai-session': clip.sessionId,
      },
    );
    return Transcription(
      text: '${data['text'] ?? ''}'.trim(),
      languageCode: data['languageCode'] as String?,
    );
  }

  @override
  Future<DraftResult> draft(DraftRequest request) async => DraftResult.fromJson(
    await _invoke('dantai-draft', body: request.toJson()),
  );

  Future<Map<String, Object?>> _invoke(
    String function, {
    required Object body,
    Map<String, String>? headers,
  }) async {
    try {
      final response = await client.functions.invoke(
        function,
        body: body,
        headers: headers,
      );
      final data = response.data;
      if (data is Map) return data.cast<String, Object?>();
      throw const DantaiException(DantaiFailure.failed, 'unexpected body');
    } on FunctionException catch (e) {
      final kind = _failureOf(e);
      // The status and the server's code only: never the request.
      _log.warning('$function failed (${e.status}, ${kind.name})');
      throw DantaiException(kind, 'HTTP ${e.status}');
    } on SocketException catch (e) {
      throw DantaiException(DantaiFailure.offline, e.message);
    }
  }

  /// Maps a function error to what the dentist is told. The functions
  /// answer `{error: <code>}`; a status with no code (the gateway refusing
  /// the session, a timeout) is read from the status.
  static DantaiFailure _failureOf(FunctionException e) {
    // Status 0: the request never reached the server.
    if (e.status == 0) return DantaiFailure.offline;
    final details = e.details;
    final code = details is Map ? details['error'] : null;
    return switch (code) {
      'not_enabled' => DantaiFailure.notEnabled,
      'not_allowed' => DantaiFailure.notAllowed,
      'rejected' => DantaiFailure.rejected,
      'busy' => DantaiFailure.busy,
      'failed' => DantaiFailure.failed,
      _ => switch (e.status) {
        401 || 403 => DantaiFailure.notAllowed,
        429 || 503 || 504 => DantaiFailure.busy,
        _ => DantaiFailure.failed,
      },
    };
  }
}
