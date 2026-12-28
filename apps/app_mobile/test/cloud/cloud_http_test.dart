import 'dart:async';
import 'dart:io';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/cloud_http.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Against a real server on this computer that takes requests and, while
/// [_Server.hanging] is not used up, never answers them: what a phone sees when its
/// connection dies without an error.
void main() {
  const limit = Duration(milliseconds: 200);
  late _Server server;
  late CloudHttpClient http;
  late SupabaseClient client;

  setUp(() async {
    server = await _Server.start();
    http = CloudHttpClient(
      readLimit: limit,
      writeLimit: limit,
      authLimit: limit,
      functionLimit: limit,
    );
    client = SupabaseClient(
      'http://127.0.0.1:${server.port}',
      'anon',
      httpClient: http,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
  });

  tearDown(() async {
    await client.dispose();
    http.close();
    await server.stop();
  });

  Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  test('a sync whose request hangs gives it up and finishes', () async {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final engine = SupabaseSyncEngine(
      client: client,
      db: db,
      clinicId: 'clinic-1',
      accessTokenProvider: () async => 'token',
      requireLink: false,
    );
    addTearDown(engine.dispose);
    server.hanging = 1;
    await engine.syncNow().timeout(const Duration(seconds: 10));
    expect(server.hanging, 0);
    expect(engine.current.status, SyncStatus.idle);
  });

  test('the connection of a change given up on is closed', () async {
    // Left open, it could still deliver the old state of the row after a
    // newer one.
    final phone = Completer<void>();
    final raw = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(raw.close);
    raw.listen((s) => s.listen((_) {}, onDone: phone.complete));
    await expectLater(
      http.post(
        Uri.parse('http://127.0.0.1:${raw.port}/rest/v1/patients'),
        body: '[{"id":"a"}]',
      ),
      throwsA(isA<TimeoutException>()),
    );
    await phone.future.timeout(const Duration(seconds: 2));
    // The next one goes out on a new connection.
    expect((await http.post(at('/rest/v1/patients'))).statusCode, 200);
  });

  for (final path in ['/auth/v1/token', '/functions/v1/dantai-draft']) {
    test('$path ends when there is no answer, or half of one', () async {
      server.hanging = 1;
      await expectLater(http.post(at(path)), throwsA(isA<TimeoutException>()));
      server.halfway = true;
      await expectLater(http.post(at(path)), throwsA(isA<TimeoutException>()));
      server.halfway = false;
      expect((await http.post(at(path))).body, '[]');
    });
  }

  test('files are given the time they need', () {
    final limits = CloudHttpClient();
    addTearDown(limits.close);
    Duration? limit(String method, String path) =>
        limits.limitFor(method, at(path));
    expect(limit('POST', '/storage/v1/object/clinic-files/a.jpg'), isNull);
    expect(limit('POST', '/auth/v1/token'), authTimeLimit);
    expect(limit('POST', '/functions/v1/dantai-draft'), functionTimeLimit);
    expect(limit('GET', '/rest/v1/patients'), readTimeLimit);
    expect(limit('POST', '/rest/v1/patients'), writeTimeLimit);
  });
}

class _Server {
  _Server._(this._server) {
    _server.listen(_answer);
  }

  static Future<_Server> start() async =>
      _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  /// How many of the next requests get no answer.
  int hanging = 0;

  /// Whether answers stop after the first byte.
  bool halfway = false;

  int get port => _server.port;

  Future<void> _answer(HttpRequest request) async {
    if (hanging > 0) {
      hanging--;
      return;
    }
    final response = request.response
      ..headers.contentType = ContentType.json
      ..bufferOutput = false;
    if (halfway) {
      response.contentLength = 100;
      response.write('[');
      return response.flush();
    }
    response.write('[]');
    await response.close();
  }

  Future<void> stop() => _server.close(force: true);
}
