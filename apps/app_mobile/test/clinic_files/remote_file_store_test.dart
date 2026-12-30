import 'dart:convert';

import 'package:ampdent_mobile/core/clinic_files/remote_file_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import 'files_test_support.dart';

/// What goes over the wire, and what each answer of the storage means.
void main() {
  const name = 'c1/p1/images/i1.jpg';
  late http.Request sent;

  Future<T> withAnswer<T>(
    http.Response Function() answer,
    Future<T> Function(SupabaseFileStore store) body,
  ) async {
    final client = SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      httpClient: MockClient((request) async {
        sent = request;
        return answer();
      }),
    );
    try {
      return await body(SupabaseFileStore(client));
    } finally {
      await client.dispose();
    }
  }

  http.Response json(int status, Map<String, Object?> body) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Future<FileTransferFailure?> putFailure(http.Response Function() answer) =>
      withAnswer(answer, (store) async {
        try {
          await store.put(name, jpeg(1), contentType: 'image/jpeg');
          return null;
        } on FileTransferException catch (e) {
          return e.failure;
        }
      });

  test('a file is added, never written over', () async {
    final failure = await putFailure(
      () => json(200, {'Key': 'clinic-media/$name'}),
    );
    expect(failure, isNull);
    expect(sent.method, 'POST');
    expect(sent.url.path, '/storage/v1/object/clinic-media/$name');
    expect(sent.headers['x-upsert'], 'false');
    expect(latin1.decode(sent.bodyBytes), contains('image/jpeg'));
  });

  test('a file already there counts as copied', () async {
    expect(
      await putFailure(
        () => json(400, {
          'statusCode': '409',
          'error': 'Duplicate',
          'message': 'The resource already exists',
        }),
      ),
      isNull,
    );
    expect(
      await putFailure(
        () => json(409, {'code': 'KeyAlreadyExists', 'message': 'exists'}),
      ),
      isNull,
    );
  });

  test('each refusal says what to do next', () async {
    Future<void> expectFailure(int status, FileTransferFailure failure) async =>
        expect(
          await putFailure(() => json(status, {'message': 'x'})),
          failure,
          reason: '$status',
        );
    await expectFailure(401, FileTransferFailure.noAccess);
    await expectFailure(403, FileTransferFailure.noAccess);
    await expectFailure(402, FileTransferFailure.overPlan);
    await expectFailure(413, FileTransferFailure.refused);
    await expectFailure(400, FileTransferFailure.refused);
    await expectFailure(429, FileTransferFailure.offline);
    await expectFailure(500, FileTransferFailure.offline);
    await expectFailure(540, FileTransferFailure.offline);
    expect(
      await putFailure(() => throw http.ClientException('no route')),
      FileTransferFailure.offline,
    );
  });

  test('a download gives the bytes, or null when nothing is there', () async {
    expect(
      await withAnswer(
        () => http.Response.bytes(jpeg(4), 200),
        (store) => store.get(name),
      ),
      jpeg(4),
    );
    // Storage answers a missing file with 400 and the real status inside.
    for (final answer in [
      json(400, {
        'statusCode': '404',
        'error': 'not_found',
        'message': 'Object not found',
      }),
      json(404, {'code': 'NoSuchKey', 'message': 'Object not found'}),
    ]) {
      expect(await withAnswer(() => answer, (s) => s.get(name)), isNull);
    }
    await expectLater(
      withAnswer(() => json(503, {'message': 'x'}), (s) => s.get(name)),
      throwsA(isA<FileTransferException>()),
    );
  });

  test('a photo gets minutes on a poor connection, a signature seconds', () {
    expect(transferTimeout(6 * 1024), const Duration(seconds: 32));
    expect(transferTimeout(1024 * 1024), const Duration(seconds: 235));
  });
}
