// Every call the site makes to the server, and nothing else: no page logic, no storage. The request
// form and the admin panel get short answers ({ ok } or { ok: false, reason }) and never see a
// status code or a server message. `fetchImpl` is the browser's fetch; tests pass their own.
//
// The server side is supabase/migrations/0023_account_requests.sql (the RPCs) and
// supabase/functions/account-approve (the approval).

/** True when the built site knows its server and our contact address (js/config.js). */
export function isConfigured(config) {
  return Boolean(config && config.supabaseUrl && config.supabaseKey && config.contactEmail);
}

/**
 * Headers for a call. The project key always travels as `apikey`. A signed-in admin's token goes
 * in Authorization. Without one, only a key of the older kind (a JWT, "eyJ...") is repeated there;
 * a publishable key ("sb_publishable_...") is not a token and the server refuses it in that place.
 */
export function headersFor(key, accessToken) {
  const headers = { apikey: key, 'Content-Type': 'application/json' };
  if (accessToken) headers.Authorization = `Bearer ${accessToken}`;
  else if (key.startsWith('eyJ')) headers.Authorization = `Bearer ${key}`;
  return headers;
}

/** Why a call to the database's API failed, from its status and the error code in its body. */
function reasonFor(status, body) {
  const code = typeof body?.code === 'string' ? body.code : '';
  if (code === 'AR001') return 'busy';
  if (code === 'AR002') return 'not_waiting';
  if (code === '22023') return 'invalid';
  if (code.startsWith('PGRST3') || status === 401) return 'signed_out';
  if (code === '42501' || status === 403) return 'not_allowed';
  return 'failed';
}

export function createApi(config, fetchImpl = globalThis.fetch) {
  const base = String(config.supabaseUrl).replace(/\/+$/, '');
  const key = config.supabaseKey;

  /** One POST with a JSON body. Never throws: a network failure is the answer 'offline'. */
  async function post(path, payload, accessToken) {
    let response;
    try {
      response = await fetchImpl(`${base}${path}`, {
        method: 'POST',
        headers: headersFor(key, accessToken),
        body: JSON.stringify(payload ?? {}),
      });
    } catch {
      return { status: 0, body: null, offline: true };
    }
    let body = null;
    try {
      const text = await response.text();
      body = text ? JSON.parse(text) : null;
    } catch {
      body = null;
    }
    return { status: response.status, body, offline: false };
  }

  async function rpc(name, args, accessToken) {
    const res = await post(`/rest/v1/rpc/${name}`, args, accessToken);
    if (res.offline) return { ok: false, reason: 'offline' };
    if (res.status < 200 || res.status >= 300) return { ok: false, reason: reasonFor(res.status, res.body) };
    return { ok: true, data: res.body };
  }

  return {
    /** The form: stores a waiting request. The answer is the same for a new and a known address. */
    async requestAccount(email, clinicName) {
      const res = await rpc('request_account', { p_email: email, p_clinic_name: clinicName });
      return res.ok ? { ok: true } : { ok: false, reason: res.reason };
    },

    /** Signs an admin in. The session is returned to the caller and kept nowhere here. */
    async signIn(email, password) {
      const res = await post('/auth/v1/token?grant_type=password', { email, password });
      if (res.offline) return { ok: false, reason: 'offline' };
      if (res.status === 429) return { ok: false, reason: 'too_many' };
      if (res.status === 400 || res.status === 401 || res.status === 422) return { ok: false, reason: 'wrong' };
      const token = res.body?.access_token;
      if (res.status !== 200 || typeof token !== 'string' || !token) return { ok: false, reason: 'failed' };
      const seconds = Number(res.body.expires_in) > 0 ? Number(res.body.expires_in) : 3600;
      return {
        ok: true,
        session: {
          accessToken: token,
          email: typeof res.body.user?.email === 'string' ? res.body.user.email : email,
          expiresAt: Date.now() + seconds * 1000,
        },
      };
    },

    /** Ends the session on the server. Best effort: the page forgets the token either way. */
    async signOut(session) {
      await post('/auth/v1/logout?scope=local', {}, session.accessToken);
    },

    async isAdmin(session) {
      const res = await rpc('is_platform_admin', {}, session.accessToken);
      if (!res.ok) return { ok: false, reason: res.reason };
      return { ok: true, admin: res.data === true };
    },

    async listRequests(session) {
      const res = await rpc('list_account_requests', {}, session.accessToken);
      if (!res.ok) return { ok: false, reason: res.reason };
      const rows = Array.isArray(res.data) ? res.data : [];
      return {
        ok: true,
        requests: rows.map((row) => ({
          id: String(row.id),
          email: String(row.email ?? ''),
          clinicName: String(row.clinic_name ?? ''),
          status: String(row.status ?? ''),
          createdAt: row.created_at ?? null,
          decidedAt: row.decided_at ?? null,
          hasAccount: row.has_account === true,
        })),
      };
    },

    /** Declines a waiting request. `declined` is false when it had been decided already. */
    async declineRequest(session, requestId) {
      const res = await rpc('decline_account_request', { p_request: requestId }, session.accessToken);
      if (!res.ok) return { ok: false, reason: res.reason };
      return { ok: true, declined: res.data === true };
    },

    /**
     * Approves a waiting request: the server creates the account and answers with its temporary
     * password, once. The caller shows it and keeps it nowhere.
     */
    async approveRequest(session, requestId) {
      const res = await post('/functions/v1/account-approve', { requestId }, session.accessToken);
      if (res.offline) return { ok: false, reason: 'offline' };
      if (res.status === 200 && typeof res.body?.temporaryPassword === 'string' && res.body.temporaryPassword) {
        return { ok: true, email: String(res.body.email ?? ''), temporaryPassword: res.body.temporaryPassword };
      }
      const known = { not_signed_in: 'signed_out', not_allowed: 'not_allowed', not_waiting: 'not_waiting', account_exists: 'account_exists' };
      const code = typeof res.body?.error === 'string' ? res.body.error : '';
      if (known[code]) return { ok: false, reason: known[code] };
      if (res.status === 401) return { ok: false, reason: 'signed_out' };
      return { ok: false, reason: 'failed' };
    },
  };
}
