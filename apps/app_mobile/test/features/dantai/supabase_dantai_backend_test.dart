import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/supabase_dantai_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseDantaiBackend _backend(MockClientHandler handler) =>
    SupabaseDantaiBackend(
      SupabaseClient(
        'http://localhost:54321',
        'test-anon-key',
        httpClient: MockClient(handler),
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      ),
    );

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

final SpeechClip _clip = SpeechClip(
  clinicId: 'clinic-1',
  sessionId: 'session-1',
  sequence: 0,
  wav: wavFromPcm16(Uint8List(640)),
  duration: const Duration(milliseconds: 20),
);

const DraftRequest _request = DraftRequest(
  clinicId: 'clinic-1',
  sessionId: 'session-1',
  transcript: 'pain in 36',
  context: PatientContext(ageYears: 36),
  drugNames: ['Amoxicillin'],
);

void main() {
  test(
    'a clip is posted as WAV with the clinic and session in headers',
    () async {
      late http.Request seen;
      final backend = _backend((request) async {
        seen = request;
        return _json({'text': ' pain in 36 ', 'languageCode': 'en-IN'});
      });
      final heard = await backend.transcribe(_clip);
      expect(heard.text, 'pain in 36');
      expect(heard.languageCode, 'en-IN');
      expect(seen.method, 'POST');
      expect(seen.url.path, '/functions/v1/dantai-transcribe');
      // Nothing about the dictation travels in the URL.
      expect(seen.url.query, isEmpty);
      expect(seen.headers['Content-Type'], 'audio/wav');
      expect(seen.headers['x-dantai-clinic'], 'clinic-1');
      expect(seen.headers['x-dantai-session'], 'session-1');
      expect(seen.bodyBytes, _clip.wav);
    },
  );

  test('a draft request is posted as JSON and its answer parsed', () async {
    late http.Request seen;
    final backend = _backend((request) async {
      seen = request;
      return _json({
        'draft': {
          'note': {'chiefComplaint': 'Pain in 36'},
          'history': {
            'answers': <Object>[],
            'allergies': <Object>[],
            'noKnownAllergies': true,
            'medications': <Object>[],
          },
          'prescription': <Object>[],
        },
        'questions': [
          {'id': 'duration', 'text': 'Since when?'},
        ],
      });
    });
    final result = await backend.draft(_request);
    expect(seen.url.path, '/functions/v1/dantai-draft');
    expect(seen.url.query, isEmpty);
    expect(jsonDecode(seen.body), _request.toJson());
    expect(result.draft.note['chiefComplaint'], 'Pain in 36');
    expect(result.draft.history.noKnownAllergies, isTrue);
    expect(result.questions.single.id, 'duration');
  });

  test(
    'the server\'s error codes become failures the dentist is told',
    () async {
      Future<DantaiFailure> failureOf(http.Response response) async {
        try {
          await _backend((_) async => response).draft(_request);
        } on DantaiException catch (e) {
          return e.kind;
        }
        fail('expected a DantaiException');
      }

      expect(
        await failureOf(_json({'error': 'not_enabled'}, 403)),
        DantaiFailure.notEnabled,
      );
      expect(
        await failureOf(_json({'error': 'not_allowed'}, 403)),
        DantaiFailure.notAllowed,
      );
      expect(
        await failureOf(_json({'error': 'rejected', 'message': 'x'}, 400)),
        DantaiFailure.rejected,
      );
      expect(
        await failureOf(_json({'error': 'busy'}, 503)),
        DantaiFailure.busy,
      );
      expect(
        await failureOf(_json({'error': 'failed'}, 502)),
        DantaiFailure.failed,
      );
      // No code from the function: the gateway or the platform answered.
      expect(
        await failureOf(_json({'message': 'Invalid JWT'}, 401)),
        DantaiFailure.notAllowed,
      );
      expect(await failureOf(http.Response('', 504)), DantaiFailure.busy);
      expect(await failureOf(http.Response('boom', 500)), DantaiFailure.failed);
      // A success that is not the expected JSON object.
      expect(await failureOf(_json(['nope'])), DantaiFailure.failed);
    },
  );

  test('no connection is reported as offline', () async {
    final backend = _backend(
      (_) async => throw const SocketException('Failed host lookup'),
    );
    await expectLater(
      backend.transcribe(_clip),
      throwsA(
        isA<DantaiException>().having(
          (e) => e.kind,
          'kind',
          DantaiFailure.offline,
        ),
      ),
    );
  });
}
