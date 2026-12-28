/// Time limits for every request to the project. Dart sets none, and on
/// mobile data a request can hang without an error (the phone changed from
/// Wi-Fi to mobile data, a tower dropped the connection). One such request
/// would keep the sync waiting, with nothing sent or received, until the app
/// is closed and opened again.
library;

import 'dart:async';

import 'package:http/http.dart' as http;

/// Longest wait for one page of 1,000 rows: long enough for a slow
/// connection to get it across. The Supabase client asks for a page up to
/// three times more.
const Duration readTimeLimit = Duration(minutes: 1);

/// Longest wait for one batch of 200 changes, or a database function. A slow
/// connection sends more slowly than it receives.
const Duration writeTimeLimit = Duration(minutes: 2);

/// Longest wait for a sign-in or for a new access token. Every other request
/// waits for the token.
const Duration authTimeLimit = Duration(seconds: 30);

/// Longest wait for an Edge Function. The platform ends one after 150
/// seconds.
const Duration functionTimeLimit = Duration(minutes: 3);

/// HTTP client that ends a request with a [TimeoutException] when the whole
/// answer has not arrived within the limit for its address. Storage has no
/// limit here, since how long a file takes depends on its size.
///
/// Not `PostgrestClientOptions.requestTimeout`: it cancels a request that is
/// still being sent, but does nothing once the phone waits for the answer
/// (`dart:io` ignores an abort by then), which is where a request hangs.
/// `test/cloud/cloud_http_test.dart` has that case.
class CloudHttpClient extends http.BaseClient {
  /// Creates the client; tests give shorter limits.
  CloudHttpClient({
    this.readLimit = readTimeLimit,
    this.writeLimit = writeTimeLimit,
    this.authLimit = authTimeLimit,
    this.functionLimit = functionTimeLimit,
  });

  /// Limit for a `GET` or `HEAD` of `/rest/v1/`.
  final Duration readLimit;

  /// Limit for every other request to `/rest/v1/`.
  final Duration writeLimit;

  /// Limit for `/auth/v1/`.
  final Duration authLimit;

  /// Limit for `/functions/v1/`.
  final Duration functionLimit;

  /// Connections of the database requests, apart from the others so that
  /// they can be dropped together.
  http.Client _rest = http.Client();
  final http.Client _others = http.Client();

  static bool _isRest(Uri url) => url.path.contains('/rest/v1/');

  /// The limit for a request to [url], or null for none.
  Duration? limitFor(String method, Uri url) => _isRest(url)
      ? (method == 'GET' || method == 'HEAD' ? readLimit : writeLimit)
      : url.path.contains('/auth/v1/')
      ? authLimit
      : url.path.contains('/functions/v1/')
      ? functionLimit
      : null;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final rest = _isRest(request.url);
    final client = rest ? _rest : _others;
    final limit = limitFor(request.method, request.url);
    if (limit == null) return client.send(request);
    try {
      return await _whole(client, request).timeout(limit);
    } on TimeoutException {
      if (rest) _dropRest(client);
      rethrow;
    }
  }

  /// Drops the connections of [client] and starts with new ones. What still
  /// lay in the hanging one must not reach the server after all: by then it
  /// could put an older state of a row over a newer one.
  void _dropRest(http.Client client) {
    if (!identical(client, _rest)) return;
    _rest = http.Client();
    client.close();
  }

  /// The answer with its body already read, so a connection that dies after
  /// the headers counts against the limit too.
  static Future<http.StreamedResponse> _whole(
    http.Client client,
    http.BaseRequest request,
  ) async {
    final response = await client.send(request);
    final body = await response.stream.toBytes();
    return http.StreamedResponse(
      http.ByteStream.fromBytes(body),
      response.statusCode,
      contentLength: body.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() {
    _rest.close();
    _others.close();
  }
}
