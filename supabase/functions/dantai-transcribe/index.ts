// dantai-transcribe
// One clip of a dentist's dictation in, its text out. The phone posts a WAV of at most 30 seconds
// (16 kHz mono 16-bit, cut at a pause by packages/dantai's segmenter) with the caller's Supabase JWT;
// the clinic and the dictation session travel in headers:
//   x-dantai-clinic: <clinic uuid>     x-dantai-session: <session uuid>
// The function checks the caller through app.dantai_gate (a dentist of the clinic, add-on switched
// on), sends the clip to Sarvam, books the clip's length to the meter and returns
//   { text, languageCode }
// Errors are { error: not_enabled | not_allowed | rejected | busy | failed }.
// Nothing is stored: not the audio, not the text. Logs carry ids, lengths and error codes only.
// Environment: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (platform), SARVAM_API_KEY,
// optional DANTAI_STT_MODEL (saaras:v4), DANTAI_STT_MODE (codemix), DANTAI_STT_LANGUAGE (unknown).

import {
  bookUsage,
  dantaiError,
  isUuid,
  passGate,
  serviceClient,
  userClient,
} from '../_shared/dantai_auth.ts';
import { DANTAI_KEYTERMS } from '../_shared/dantai_keyterms.ts';
import { MAX_CLIP_MS, readWav, transcribeWithSarvam } from '../_shared/sarvam.ts';
import { json, requireEnv } from '../_shared/supabase.ts';

/** 30 s of 16 kHz 16-bit mono is 960 kB; anything much larger is not a clip from the app. */
const MAX_BODY_BYTES = 1_200_000;

Deno.serve(async (req) => {
  if (req.method !== 'POST') return dantaiError('rejected', 405, 'POST only');
  const sessionId = req.headers.get('x-dantai-session');
  if (!isUuid(sessionId)) return dantaiError('rejected', 400, 'x-dantai-session must be a uuid');

  const gated = await passGate(userClient(req), req.headers.get('x-dantai-clinic'));
  if (!gated.ok) return gated.response;

  const wav = new Uint8Array(await req.arrayBuffer());
  if (wav.length > MAX_BODY_BYTES) return dantaiError('rejected', 413, 'clip is too large');
  const info = readWav(wav);
  if (!info) return dantaiError('rejected', 400, 'body must be a PCM WAV file');
  if (info.durationMs > MAX_CLIP_MS) {
    return dantaiError('rejected', 400, 'clip is longer than 30 s');
  }
  if (info.durationMs === 0) return json({ text: '', languageCode: null });

  const result = await transcribeWithSarvam(wav, {
    apiKey: requireEnv('SARVAM_API_KEY'),
    model: Deno.env.get('DANTAI_STT_MODEL') ?? 'saaras:v4',
    mode: Deno.env.get('DANTAI_STT_MODE') ?? 'codemix',
    languageCode: Deno.env.get('DANTAI_STT_LANGUAGE') ?? 'unknown',
    keyterms: DANTAI_KEYTERMS,
  });
  if (!result.ok) {
    console.error(
      `dantai-transcribe sarvam ${result.status} ${result.code} session=${sessionId} ms=${info.durationMs}`,
    );
    if (result.retryable) return dantaiError('busy', 503);
    // A clip the service will not read is the caller's to fix; a key or credit problem is ours.
    return result.status === 400 ? dantaiError('rejected', 400) : dantaiError('failed', 502);
  }

  await bookUsage(serviceClient(), {
    gate: gated.gate,
    sessionId,
    kind: 'speech',
    audioMs: info.durationMs,
    model: Deno.env.get('DANTAI_STT_MODEL') ?? 'saaras:v4',
  });
  console.log(`dantai-transcribe ok session=${sessionId} ms=${info.durationMs}`);
  return json({ text: result.transcript, languageCode: result.languageCode });
});
