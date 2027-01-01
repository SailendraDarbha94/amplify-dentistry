// account_approval.ts
// What account-approve does, apart from talking to Supabase: check the caller against the request
// (app.account_request_to_approve, run under the caller's own JWT so the database decides who is a
// platform admin), make the account with a temporary password, and book the approval
// (app.record_account_approval, service role). The password is made here, returned once in the
// answer and kept nowhere: not in the database, not in a log line.

import { isUuid, type RpcClient } from './dantai_auth.ts';

/** Error codes the admin panel understands (apps/website/js/api.js). */
export type ApprovalErrorCode =
  | 'not_signed_in'
  | 'not_allowed'
  | 'not_waiting'
  | 'account_exists'
  | 'rejected'
  | 'failed';

/**
 * The panel is a page on another origin, so every answer carries these. Any origin may call: what
 * lets a caller through is the admin's token, which only the signed-in panel holds, not where the
 * request comes from.
 */
export const CORS_HEADERS: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Max-Age': '86400',
};

/** An answer for the panel: never cached, since one of them carries a password. */
export function approvalJson(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

export function approvalError(code: ApprovalErrorCode, status: number): Response {
  return approvalJson({ error: code }, status);
}

// Letters and digits that are not mistaken for one another when read out or copied by hand:
// no i, l, o, I, L, O, 0 or 1.
const LOWER = 'abcdefghjkmnpqrstuvwxyz';
const UPPER = 'ABCDEFGHJKMNPQRSTUVWXYZ';
const DIGITS = '23456789';
const ALPHABET = LOWER + UPPER + DIGITS;

/**
 * A temporary password: sixteen characters in four groups, `Kp7m-Rw3x-Tn9c-Hv4q`, with at least
 * one small letter, one capital and one digit (about 92 bits). `randomBytes` is the platform's
 * generator; tests pass their own.
 */
export function temporaryPassword(
  randomBytes: (count: number) => Uint8Array = (n) => crypto.getRandomValues(new Uint8Array(n)),
): string {
  // Bytes at or above this would favour the first letters of the alphabet, so they are thrown away.
  const fair = 256 - (256 % ALPHABET.length);
  for (;;) {
    let chars = '';
    while (chars.length < 16) {
      for (const byte of randomBytes(32)) {
        if (byte < fair && chars.length < 16) chars += ALPHABET[byte % ALPHABET.length];
      }
    }
    const has = (set: string) => [...chars].some((c) => set.includes(c));
    if (has(LOWER) && has(UPPER) && has(DIGITS)) return chars.match(/.{4}/g)!.join('-');
  }
}

/** What the sign-in service said when asked to create the account, reduced to what matters here. */
export type CreateResult =
  | { ok: true; userId: string }
  | { ok: false; reason: 'exists' | 'failed' };

/** The sign-in service's error for an address that already has an account, in its several spellings. */
export function isAccountExistsError(
  error: { code?: string; status?: number; message?: string },
): boolean {
  if (error.code === 'email_exists' || error.code === 'user_already_exists') return true;
  return error.status === 422 &&
    /already (been )?registered|already exists/i.test(error.message ?? '');
}

/** Creating and removing an account: the service-role client in the function, a stub in tests. */
export interface AccountMaker {
  create(email: string, password: string): Promise<CreateResult>;
  remove(userId: string): Promise<boolean>;
}

export interface ApprovalDeps {
  /** Acts as the caller: the request's own bearer token. */
  caller: RpcClient;
  /** Acts as the service role. */
  service: RpcClient;
  accounts: AccountMaker;
  password: () => string;
}

/**
 * Approves one request. Nothing is created before the database has said that the caller is a
 * platform admin and the request is still waiting; an account made for a request that someone else
 * decided in between is removed again.
 */
export async function approveAccountRequest(
  deps: ApprovalDeps,
  requestId: unknown,
): Promise<Response> {
  if (!isUuid(requestId)) return approvalError('rejected', 400);

  const asked = await deps.caller.rpc('account_request_to_approve', { p_request: requestId });
  if (asked.error) {
    const code = asked.error.code ?? '';
    if (code === 'AR002') return approvalError('not_waiting', 409);
    if (code === '42501') return approvalError('not_allowed', 403);
    // PostgREST's own codes for a token it will not take (expired, malformed, wrong signature).
    if (code.startsWith('PGRST3')) return approvalError('not_signed_in', 401);
    console.error('account_request_to_approve failed', code);
    return approvalError('failed', 500);
  }
  const info = (asked.data ?? {}) as Record<string, unknown>;
  if (typeof info.email !== 'string' || !info.email || !isUuid(info.adminId)) {
    console.error('account_request_to_approve returned no request');
    return approvalError('failed', 500);
  }

  const password = deps.password();
  const made = await deps.accounts.create(info.email, password);
  if (!made.ok) {
    return made.reason === 'exists'
      ? approvalError('account_exists', 409)
      : approvalError('failed', 502);
  }

  const booked = await deps.service.rpc('record_account_approval', {
    p_request: requestId,
    p_user: made.userId,
    p_admin: info.adminId,
  });
  if (booked.error || booked.data !== true) {
    // The request was decided while the account was being made, or the booking failed: the
    // account must not stay behind with a password nobody was shown.
    const removed = await deps.accounts.remove(made.userId);
    console.error(
      'record_account_approval did not book',
      JSON.stringify({
        request: requestId,
        user: made.userId,
        removed,
        code: booked.error?.code ?? null,
      }),
    );
    return booked.error ? approvalError('failed', 500) : approvalError('not_waiting', 409);
  }

  console.log(`account-approve ok request=${requestId} user=${made.userId}`);
  return approvalJson({ email: info.email, temporaryPassword: password });
}
