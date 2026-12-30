// sarvam.ts
// Sarvam speech-to-text (Saaras) over its synchronous REST endpoint: one clip of at most 30 seconds per
// request, multipart form, `api-subscription-key` header. Reference:
// https://docs.sarvam.ai/api-reference/speech-to-text/transcribe
// The key lives in the function's secrets (SARVAM_API_KEY); nothing here logs audio or transcripts.

export const SARVAM_URL = 'https://api.sarvam.ai/speech-to-text';

/** Longest clip the REST endpoint takes. */
export const MAX_CLIP_MS = 30_000;

/** Sarvam's limits on `keyterms` (saaras:v4 only). */
export const MAX_KEYTERMS = 50;
export const MAX_KEYTERM_LENGTH = 64;

export interface SarvamOptions {
  apiKey: string;
  /** `saaras:v4` unless overridden. */
  model: string;
  /** `codemix`: English words in English, Indic words in their own script. */
  mode: string;
  /** BCP-47 code, or `unknown` to let the service detect it. */
  languageCode: string;
  /** Words to listen for (drug names, dental terms). */
  keyterms: readonly string[];
}

export type SarvamResult =
  | { ok: true; transcript: string; languageCode: string | null }
  | { ok: false; status: number; code: string; retryable: boolean; message: string };

export interface WavInfo {
  durationMs: number;
  sampleRate: number;
  channels: number;
  bitsPerSample: number;
}

/**
 * Reads the header of a PCM WAV file. Null when the bytes are not one. The duration comes from the
 * data chunk and the byte rate, so the meter never trusts a length the phone claims.
 */
export function readWav(bytes: Uint8Array): WavInfo | null {
  if (bytes.length < 44) return null;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const tag = (offset: number) => String.fromCharCode(...bytes.subarray(offset, offset + 4));
  if (tag(0) !== 'RIFF' || tag(8) !== 'WAVE') return null;
  let offset = 12;
  let format: { channels: number; sampleRate: number; byteRate: number; bits: number } | null =
    null;
  while (offset + 8 <= bytes.length) {
    const id = tag(offset);
    const size = view.getUint32(offset + 4, true);
    const body = offset + 8;
    if (id === 'fmt ' && body + 16 <= bytes.length) {
      if (view.getUint16(body, true) !== 1) return null; // PCM only
      format = {
        channels: view.getUint16(body + 2, true),
        sampleRate: view.getUint32(body + 4, true),
        byteRate: view.getUint32(body + 8, true),
        bits: view.getUint16(body + 14, true),
      };
    } else if (id === 'data') {
      if (!format || format.byteRate === 0) return null;
      const dataBytes = Math.min(size, bytes.length - body);
      return {
        durationMs: Math.round((dataBytes / format.byteRate) * 1000),
        sampleRate: format.sampleRate,
        channels: format.channels,
        bitsPerSample: format.bits,
      };
    }
    offset = body + size + (size % 2);
  }
  return null;
}

/** Trims the key terms to what Sarvam accepts: no blanks or repeats, 64 characters, 50 terms. */
export function cleanKeyterms(terms: readonly string[]): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const raw of terms) {
    const term = raw.trim();
    const key = term.toLowerCase();
    if (!term || term.length > MAX_KEYTERM_LENGTH || seen.has(key)) continue;
    seen.add(key);
    out.push(term);
    if (out.length === MAX_KEYTERMS) break;
  }
  return out;
}

export function buildSarvamForm(wav: Uint8Array, options: SarvamOptions): FormData {
  const form = new FormData();
  // A copy with its own ArrayBuffer: Blob does not take a view over a SharedArrayBuffer.
  form.append('file', new Blob([new Uint8Array(wav)], { type: 'audio/wav' }), 'clip.wav');
  form.append('model', options.model);
  form.append('mode', options.mode);
  form.append('language_code', options.languageCode);
  const keyterms = cleanKeyterms(options.keyterms);
  // Key terms are a saaras:v4 feature; any other model refuses the field.
  if (keyterms.length > 0 && options.model === 'saaras:v4') {
    form.append('keyterms', JSON.stringify(keyterms));
  }
  return form;
}

/** Sarvam's error codes that mean "not now" rather than "never". */
const RETRYABLE_CODES = new Set([
  'rate_limit_exceeded_error',
  'model_rate_limit_exceeded_error',
  'audio_duration_busy_error',
  'internal_server_error',
  'model_call_failed',
  'model_overloaded',
]);

export async function parseSarvamResponse(response: Response): Promise<SarvamResult> {
  let body: Record<string, unknown> = {};
  try {
    const parsed = await response.json();
    if (parsed && typeof parsed === 'object') body = parsed as Record<string, unknown>;
  } catch {
    // An empty or non-JSON body is handled by the status below.
  }
  if (response.ok) {
    if (typeof body.transcript !== 'string') {
      return {
        ok: false,
        status: 502,
        code: 'bad_response',
        retryable: true,
        message: 'no transcript in the response',
      };
    }
    return {
      ok: true,
      transcript: body.transcript.trim(),
      languageCode: typeof body.language_code === 'string' ? body.language_code : null,
    };
  }
  const error = (body.error ?? {}) as Record<string, unknown>;
  const code = typeof error.code === 'string' ? error.code : `http_${response.status}`;
  const message = typeof error.message === 'string'
    ? error.message
    : typeof body.detail === 'string'
    ? body.detail
    : response.statusText;
  // With a code Sarvam says which errors are worth another try; without one the status has to do.
  const retryable = typeof error.code === 'string'
    ? RETRYABLE_CODES.has(code)
    : response.status === 429 || response.status >= 500;
  return { ok: false, status: response.status, code, retryable, message };
}

export type FetchLike = (input: string, init: RequestInit) => Promise<Response>;

/** A clip of at most 30 s comes back in a few seconds; past this the service is taken as unreachable. */
export const SARVAM_TIMEOUT_MS = 20_000;

/**
 * Sends one clip. A busy or failing service is tried once more after [retryDelayMs]; a refusal
 * (bad audio, bad key, no credit) is not.
 */
export async function transcribeWithSarvam(
  wav: Uint8Array,
  options: SarvamOptions,
  fetchImpl: FetchLike = fetch,
  retryDelayMs = 400,
  timeoutMs = SARVAM_TIMEOUT_MS,
): Promise<SarvamResult> {
  let last: SarvamResult = {
    ok: false,
    status: 503,
    code: 'unreachable',
    retryable: true,
    message: 'no attempt made',
  };
  for (let attempt = 0; attempt < 2; attempt++) {
    if (attempt > 0) await new Promise((resolve) => setTimeout(resolve, retryDelayMs));
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(new Error('no answer in time')), timeoutMs);
    try {
      const response = await fetchImpl(SARVAM_URL, {
        method: 'POST',
        headers: { 'api-subscription-key': options.apiKey },
        body: buildSarvamForm(wav, options),
        signal: controller.signal,
      });
      last = await parseSarvamResponse(response);
    } catch (e) {
      last = {
        ok: false,
        status: 503,
        code: 'unreachable',
        retryable: true,
        message: e instanceof Error ? e.message : String(e),
      };
    } finally {
      clearTimeout(timer);
    }
    if (last.ok || !last.retryable) return last;
  }
  return last;
}
