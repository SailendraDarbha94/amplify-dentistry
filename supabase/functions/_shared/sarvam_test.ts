import { assert, assertEquals, assertFalse } from '@std/assert';
import {
  buildSarvamForm,
  cleanKeyterms,
  type FetchLike,
  MAX_KEYTERMS,
  parseSarvamResponse,
  readWav,
  SARVAM_URL,
  type SarvamOptions,
  transcribeWithSarvam,
} from './sarvam.ts';
import { DANTAI_KEYTERMS } from './dantai_keyterms.ts';

/** A PCM WAV of [ms] of silence at 16 kHz mono 16-bit. */
function wav(ms: number, extraChunk = false): Uint8Array {
  const dataBytes = (16000 * 2 * ms) / 1000;
  const extra = extraChunk ? 12 : 0; // a 'LIST' chunk of 4 bytes before 'data'
  const bytes = new Uint8Array(44 + extra + dataBytes);
  const view = new DataView(bytes.buffer);
  const tag = (offset: number, text: string) => {
    for (let i = 0; i < 4; i++) bytes[offset + i] = text.charCodeAt(i);
  };
  tag(0, 'RIFF');
  view.setUint32(4, 36 + extra + dataBytes, true);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 1, true);
  view.setUint32(24, 16000, true);
  view.setUint32(28, 32000, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  let offset = 36;
  if (extraChunk) {
    tag(offset, 'LIST');
    view.setUint32(offset + 4, 4, true);
    offset += 12;
  }
  tag(offset, 'data');
  view.setUint32(offset + 4, dataBytes, true);
  return bytes;
}

const options: SarvamOptions = {
  apiKey: 'test-key',
  model: 'saaras:v4',
  mode: 'codemix',
  languageCode: 'unknown',
  keyterms: ['Amoxicillin', 'pulpitis'],
};

function reply(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

Deno.test('readWav reads the length from the data chunk and the byte rate', () => {
  assertEquals(readWav(wav(2500)), {
    durationMs: 2500,
    sampleRate: 16000,
    channels: 1,
    bitsPerSample: 16,
  });
  assertEquals(readWav(wav(1000, true))?.durationMs, 1000);
  assertEquals(readWav(wav(0))?.durationMs, 0);
});

Deno.test('readWav refuses what is not a PCM WAV', () => {
  assertEquals(readWav(new Uint8Array(10)), null);
  assertEquals(readWav(new TextEncoder().encode('x'.repeat(100))), null);
  const compressed = wav(1000);
  new DataView(compressed.buffer).setUint16(20, 85, true); // MP3 in a WAV container
  assertEquals(readWav(compressed), null);
});

Deno.test('readWav does not trust a data size larger than the body', () => {
  const lying = wav(1000);
  new DataView(lying.buffer).setUint32(40, 32000 * 600, true); // claims ten minutes
  assertEquals(readWav(lying)?.durationMs, 1000);
});

Deno.test('cleanKeyterms keeps what Sarvam accepts', () => {
  assertEquals(cleanKeyterms([' Amoxicillin ', 'amoxicillin', '', 'x'.repeat(65), 'RCT']), [
    'Amoxicillin',
    'RCT',
  ]);
  const many = Array.from({ length: 80 }, (_, i) => `term ${i}`);
  assertEquals(cleanKeyterms(many).length, MAX_KEYTERMS);
});

Deno.test('the built-in key terms all fit and are not cut', () => {
  assertEquals(cleanKeyterms(DANTAI_KEYTERMS).length, DANTAI_KEYTERMS.length);
  assert(DANTAI_KEYTERMS.length <= MAX_KEYTERMS);
});

Deno.test('buildSarvamForm follows the REST contract', async () => {
  const form = buildSarvamForm(wav(500), options);
  const file = form.get('file');
  assert(file instanceof File);
  assertEquals(file.type, 'audio/wav');
  assertEquals((await file.arrayBuffer()).byteLength, 44 + 16000);
  assertEquals(form.get('model'), 'saaras:v4');
  assertEquals(form.get('mode'), 'codemix');
  assertEquals(form.get('language_code'), 'unknown');
  assertEquals(JSON.parse(String(form.get('keyterms'))), ['Amoxicillin', 'pulpitis']);
});

Deno.test('key terms are sent to saaras:v4 only', () => {
  assertFalse(buildSarvamForm(wav(500), { ...options, model: 'saaras:v3' }).has('keyterms'));
  assertFalse(buildSarvamForm(wav(500), { ...options, keyterms: [] }).has('keyterms'));
});

Deno.test('parseSarvamResponse reads a transcript', async () => {
  const result = await parseSarvamResponse(
    reply(200, {
      request_id: 'r1',
      transcript: '  pain in 36 since three days ',
      language_code: 'en-IN',
      language_probability: 0.98,
    }),
  );
  assertEquals(result, {
    ok: true,
    transcript: 'pain in 36 since three days',
    languageCode: 'en-IN',
  });
  const silent = await parseSarvamResponse(reply(200, { transcript: '', language_code: null }));
  assertEquals(silent, { ok: true, transcript: '', languageCode: null });
});

Deno.test('parseSarvamResponse tells a refusal from a busy service', async () => {
  const tooLong = await parseSarvamResponse(
    reply(400, {
      error: {
        code: 'invalid_request_error',
        message: 'Audio duration exceeds the maximum limit of 30 seconds',
      },
    }),
  );
  assert(!tooLong.ok);
  assertEquals([tooLong.status, tooLong.code, tooLong.retryable], [
    400,
    'invalid_request_error',
    false,
  ]);

  const badKey = await parseSarvamResponse(
    reply(403, { error: { code: 'invalid_api_key_error', message: 'Invalid API key' } }),
  );
  assert(!badKey.ok && !badKey.retryable);

  const noCredit = await parseSarvamResponse(
    reply(402, { error: { code: 'insufficient_quota_error', message: 'No credits available.' } }),
  );
  assert(!noCredit.ok && !noCredit.retryable);

  const limited = await parseSarvamResponse(
    reply(429, { error: { code: 'rate_limit_exceeded_error', message: 'slow down' } }),
  );
  assert(!limited.ok && limited.retryable);

  const seats = await parseSarvamResponse(
    reply(429, { error: { code: 'seat_budget_exhausted_error', message: 'budget' } }),
  );
  assert(!seats.ok && !seats.retryable);

  const overloaded = await parseSarvamResponse(
    reply(503, { error: { code: 'model_overloaded', message: 'busy' } }),
  );
  assert(!overloaded.ok && overloaded.retryable);

  const noBody = await parseSarvamResponse(new Response('', { status: 502 }));
  assert(!noBody.ok && noBody.retryable);
  assertEquals(noBody.code, 'http_502');

  const oldModel = await parseSarvamResponse(reply(400, { detail: 'model is deprecated' }));
  assert(!oldModel.ok && !oldModel.retryable);
  assertEquals(oldModel.message, 'model is deprecated');

  const odd = await parseSarvamResponse(reply(200, { request_id: 'r' }));
  assert(!odd.ok && odd.retryable);
});

Deno.test('transcribeWithSarvam posts the clip with the key header', async () => {
  const calls: { url: string; init: RequestInit }[] = [];
  const fetchImpl: FetchLike = (url, init) => {
    calls.push({ url, init });
    return Promise.resolve(reply(200, { transcript: 'amoxicillin 500', language_code: 'en-IN' }));
  };
  const result = await transcribeWithSarvam(wav(800), options, fetchImpl, 0);
  assertEquals(result, { ok: true, transcript: 'amoxicillin 500', languageCode: 'en-IN' });
  assertEquals(calls.length, 1);
  assertEquals(calls[0].url, SARVAM_URL);
  assertEquals(calls[0].init.method, 'POST');
  assertEquals(
    (calls[0].init.headers as Record<string, string>)['api-subscription-key'],
    'test-key',
  );
  assert(calls[0].init.body instanceof FormData);
});

Deno.test('transcribeWithSarvam tries a busy service once more, a refusal never', async () => {
  let n = 0;
  const flaky: FetchLike = () => {
    n++;
    return Promise.resolve(
      n === 1
        ? reply(503, { error: { code: 'model_overloaded', message: 'busy' } })
        : reply(200, { transcript: 'ok', language_code: 'en-IN' }),
    );
  };
  assert((await transcribeWithSarvam(wav(800), options, flaky, 0)).ok);
  assertEquals(n, 2);

  n = 0;
  const down: FetchLike = () => {
    n++;
    return Promise.reject(new Error('connection reset'));
  };
  const failed = await transcribeWithSarvam(wav(800), options, down, 0);
  assert(!failed.ok && failed.retryable);
  assertEquals(failed.code, 'unreachable');
  assertEquals(n, 2);

  n = 0;
  const refused: FetchLike = () => {
    n++;
    return Promise.resolve(reply(403, { error: { code: 'invalid_api_key_error', message: 'no' } }));
  };
  assert(!(await transcribeWithSarvam(wav(800), options, refused, 0)).ok);
  assertEquals(n, 1);
});

Deno.test('transcribeWithSarvam gives up on a service that never answers', async () => {
  let n = 0;
  const silent: FetchLike = (_, init) => {
    n++;
    return new Promise((_, reject) => {
      init.signal!.addEventListener('abort', () => reject(init.signal!.reason));
    });
  };
  const result = await transcribeWithSarvam(wav(800), options, silent, 0, 10);
  assert(!result.ok && result.retryable);
  assertEquals([result.code, result.message, n], ['unreachable', 'no answer in time', 2]);
});
