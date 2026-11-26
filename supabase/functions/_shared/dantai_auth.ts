// dantai_auth.ts
// What both dantAI functions do before and after the paid call: check the caller against the clinic
// (app.dantai_gate, run under the caller's own JWT so RLS and auth.uid() apply) and book the call to
// the meter (app.record_dantai_usage, service role). Nothing here sees audio, transcripts or drafts.

import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { json, requireEnv, serviceClient } from './supabase.ts';

/** Who is dictating: resolved by the database from the caller's JWT, never taken from the request. */
export interface Gate {
  clinicId: string;
  memberId: string;
  userId: string;
  role: string;
}

/** Error codes the app understands (`DantaiFailure` in packages/dantai). */
export type DantaiErrorCode = 'not_enabled' | 'not_allowed' | 'rejected' | 'busy' | 'failed';

export function dantaiError(code: DantaiErrorCode, status: number, message?: string): Response {
  return json({ error: code, ...(message ? { message } : {}) }, status);
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function isUuid(value: unknown): value is string {
  return typeof value === 'string' && UUID.test(value);
}

/** A client that acts as the caller: the anon key plus the request's own bearer token. */
export function userClient(req: Request): SupabaseClient {
  return createClient(requireEnv('SUPABASE_URL'), requireEnv('SUPABASE_ANON_KEY'), {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: req.headers.get('authorization') ?? '' } },
  });
}

/** The slice of the Supabase client the gate and the meter use (so tests can pass a stub). */
export interface RpcClient {
  rpc(
    fn: string,
    args: Record<string, unknown>,
  ): PromiseLike<{ data: unknown; error: { code?: string; message: string } | null }>;
}

export type GateResult = { ok: true; gate: Gate } | { ok: false; response: Response };

/**
 * Passes the caller through app.dantai_gate. The database decides: an active dentist of the clinic
 * with the add-on switched on gets through; SQLSTATE DA001 means the add-on is off, 42501 that the
 * account is not a dentist of the clinic.
 */
export async function passGate(client: RpcClient, clinicId: unknown): Promise<GateResult> {
  if (!isUuid(clinicId)) {
    return { ok: false, response: dantaiError('rejected', 400, 'clinicId must be a uuid') };
  }
  const { data, error } = await client.rpc('dantai_gate', { p_clinic: clinicId });
  if (error) {
    if (error.code === 'DA001') return { ok: false, response: dantaiError('not_enabled', 403) };
    if (error.code === '42501') return { ok: false, response: dantaiError('not_allowed', 403) };
    console.error('dantai_gate failed', error.code ?? '', error.message);
    return { ok: false, response: dantaiError('failed', 500) };
  }
  const row = (data ?? {}) as Record<string, unknown>;
  if (!isUuid(row.memberId) || !isUuid(row.userId)) {
    console.error('dantai_gate returned no member');
    return { ok: false, response: dantaiError('failed', 500) };
  }
  return {
    ok: true,
    gate: { clinicId, memberId: row.memberId, userId: row.userId, role: String(row.role ?? '') },
  };
}

export interface UsageRow {
  gate: Gate;
  sessionId: string;
  kind: 'speech' | 'draft';
  audioMs?: number;
  inputTokens?: number;
  outputTokens?: number;
  cacheReadTokens?: number;
  cacheWriteTokens?: number;
  model?: string;
}

/**
 * Books one call to the meter. A failure here is logged and not passed on: the dentist already has
 * the result, and the log line carries everything needed to book it by hand.
 */
export async function bookUsage(client: RpcClient, row: UsageRow): Promise<boolean> {
  const { error } = await client.rpc('record_dantai_usage', {
    p_clinic: row.gate.clinicId,
    p_member: row.gate.memberId,
    p_user: row.gate.userId,
    p_session: row.sessionId,
    p_kind: row.kind,
    p_audio_ms: Math.round(row.audioMs ?? 0),
    p_input_tokens: row.inputTokens ?? 0,
    p_output_tokens: row.outputTokens ?? 0,
    p_cache_read_tokens: row.cacheReadTokens ?? 0,
    p_cache_write_tokens: row.cacheWriteTokens ?? 0,
    p_model: row.model ?? null,
  });
  if (error) {
    console.error(
      'record_dantai_usage failed',
      JSON.stringify({
        clinic: row.gate.clinicId,
        member: row.gate.memberId,
        session: row.sessionId,
        kind: row.kind,
        audioMs: row.audioMs ?? 0,
        inputTokens: row.inputTokens ?? 0,
        outputTokens: row.outputTokens ?? 0,
        model: row.model ?? null,
      }),
      error.message,
    );
    return false;
  }
  return true;
}

export { serviceClient };
