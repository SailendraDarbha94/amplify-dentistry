import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createApi, headersFor, isConfigured } from '../js/api.js';

const ANON = 'eyJhbGciOiJub25lIn0.eyJyb2xlIjoiYW5vbiJ9.x';
const config = { supabaseUrl: 'https://project.supabase.co/', supabaseKey: ANON, contactEmail: 'hello@example.com' };
const session = { accessToken: 'admin-token', email: 'admin@example.com', expiresAt: Date.now() + 60_000 };

/** A fetch that records each call and answers from a list. */
function fakeFetch(...answers) {
  const calls = [];
  const fetchImpl = (url, init) => {
    calls.push({ url, method: init.method, headers: init.headers, body: JSON.parse(init.body) });
    const answer = answers.shift();
    if (answer instanceof Error) return Promise.reject(answer);
    const [status, body] = answer;
    return Promise.resolve({ status, text: () => Promise.resolve(body === null ? '' : JSON.stringify(body)) });
  };
  return { fetchImpl, calls };
}

test('the site counts as connected only with all three settings', () => {
  assert.equal(isConfigured(config), true);
  assert.equal(isConfigured({ ...config, contactEmail: '' }), false);
  assert.equal(isConfigured({ ...config, supabaseKey: '' }), false);
  assert.equal(isConfigured({ supabaseUrl: '', supabaseKey: '', contactEmail: '' }), false);
  assert.equal(isConfigured(undefined), false);
});

test('the key travels as apikey; only an older JWT key is repeated as the bearer', () => {
  assert.deepEqual(headersFor(ANON), { apikey: ANON, 'Content-Type': 'application/json', Authorization: `Bearer ${ANON}` });
  assert.deepEqual(headersFor('sb_publishable_abc'), { apikey: 'sb_publishable_abc', 'Content-Type': 'application/json' });
  // Signed in, the bearer is the admin's token with either kind of key.
  assert.equal(headersFor(ANON, 'tok').Authorization, 'Bearer tok');
  assert.equal(headersFor('sb_publishable_abc', 'tok').Authorization, 'Bearer tok');
});

test('a request goes to the form\'s RPC with the server\'s parameter names', async () => {
  const { fetchImpl, calls } = fakeFetch([204, null]);
  const result = await createApi(config, fetchImpl).requestAccount('dentist@example.com', 'Lakeside Dental Care');
  assert.deepEqual(result, { ok: true });
  assert.equal(calls[0].url, 'https://project.supabase.co/rest/v1/rpc/request_account');
  assert.equal(calls[0].method, 'POST');
  assert.deepEqual(calls[0].body, { p_email: 'dentist@example.com', p_clinic_name: 'Lakeside Dental Care' });
});

test('the form learns why a request was not taken', async () => {
  const cases = [
    [[400, { code: '22023', message: 'that is not an email address' }], 'invalid'],
    [[400, { code: 'AR001', message: 'too many requests at the moment' }], 'busy'],
    [[500, { code: 'XX000', message: 'boom' }], 'failed'],
    [[503, null], 'failed'],
    [new TypeError('Failed to fetch'), 'offline'],
  ];
  for (const [answer, reason] of cases) {
    const { fetchImpl } = fakeFetch(answer);
    assert.deepEqual(await createApi(config, fetchImpl).requestAccount('a@b.co', 'AB'), { ok: false, reason });
  }
});

test('signing in returns a session and keeps nothing', async () => {
  const { fetchImpl, calls } = fakeFetch([200, { access_token: 'tok', expires_in: 3600, user: { email: 'admin@example.com' } }]);
  const before = Date.now();
  const result = await createApi(config, fetchImpl).signIn('admin@example.com', 'pw');
  assert.equal(result.ok, true);
  assert.equal(result.session.accessToken, 'tok');
  assert.equal(result.session.email, 'admin@example.com');
  assert.ok(result.session.expiresAt >= before + 3_600_000);
  assert.equal(calls[0].url, 'https://project.supabase.co/auth/v1/token?grant_type=password');
  assert.deepEqual(calls[0].body, { email: 'admin@example.com', password: 'pw' });

  for (const [answer, reason] of [
    [[400, { error_code: 'invalid_credentials' }], 'wrong'],
    [[429, { error_code: 'over_request_rate_limit' }], 'too_many'],
    [[200, { access_token: '' }], 'failed'],
    [[500, null], 'failed'],
    [new TypeError('Failed to fetch'), 'offline'],
  ]) {
    const failing = fakeFetch(answer);
    assert.deepEqual(await createApi(config, failing.fetchImpl).signIn('a@b.co', 'pw'), { ok: false, reason });
  }
});

test('the panel\'s calls carry the admin\'s token and read the server\'s rows', async () => {
  const row = {
    id: 'r1', email: 'dentist@example.com', clinic_name: 'Lakeside Dental Care', status: 'pending',
    created_at: '2027-01-01T10:00:00Z', decided_at: null, has_account: true,
  };
  const { fetchImpl, calls } = fakeFetch([200, true], [200, [row]], [200, true], [200, false]);
  const api = createApi(config, fetchImpl);

  assert.deepEqual(await api.isAdmin(session), { ok: true, admin: true });
  assert.deepEqual(await api.listRequests(session), {
    ok: true,
    requests: [{
      id: 'r1', email: 'dentist@example.com', clinicName: 'Lakeside Dental Care', status: 'pending',
      createdAt: '2027-01-01T10:00:00Z', decidedAt: null, hasAccount: true,
    }],
  });
  assert.deepEqual(await api.declineRequest(session, 'r1'), { ok: true, declined: true });
  assert.deepEqual(await api.declineRequest(session, 'r1'), { ok: true, declined: false });

  assert.deepEqual(calls.map((c) => c.url.replace('https://project.supabase.co', '')), [
    '/rest/v1/rpc/is_platform_admin', '/rest/v1/rpc/list_account_requests',
    '/rest/v1/rpc/decline_account_request', '/rest/v1/rpc/decline_account_request',
  ]);
  assert.deepEqual(calls[2].body, { p_request: 'r1' });
  for (const call of calls) {
    assert.equal(call.headers.Authorization, 'Bearer admin-token');
    assert.equal(call.headers.apikey, ANON);
  }
});

test('the panel learns when the caller may not ask', async () => {
  for (const [answer, reason] of [
    [[403, { code: '42501', message: 'account requests are for a platform admin' }], 'not_allowed'],
    [[401, { code: 'PGRST301', message: 'JWT expired' }], 'signed_out'],
    [[401, { code: 'PGRST303', message: 'JWT expired' }], 'signed_out'],
    [[401, { message: 'no code' }], 'signed_out'],
    [new TypeError('Failed to fetch'), 'offline'],
  ]) {
    const { fetchImpl } = fakeFetch(answer);
    assert.deepEqual(await createApi(config, fetchImpl).listRequests(session), { ok: false, reason });
  }
  // A body that is not a list is an empty list, not a crash.
  const { fetchImpl } = fakeFetch([200, { unexpected: true }]);
  assert.deepEqual(await createApi(config, fetchImpl).listRequests(session), { ok: true, requests: [] });
});

test('an approval goes to the function and brings back the password once', async () => {
  const { fetchImpl, calls } = fakeFetch([200, { email: 'dentist@example.com', temporaryPassword: 'Kp7m-Rw3x-Tn9c-Hv4q' }]);
  const result = await createApi(config, fetchImpl).approveRequest(session, 'r1');
  assert.deepEqual(result, { ok: true, email: 'dentist@example.com', temporaryPassword: 'Kp7m-Rw3x-Tn9c-Hv4q' });
  assert.equal(calls[0].url, 'https://project.supabase.co/functions/v1/account-approve');
  assert.deepEqual(calls[0].body, { requestId: 'r1' });
  assert.equal(calls[0].headers.Authorization, 'Bearer admin-token');

  // The function's error codes (supabase/functions/_shared/account_approval.ts).
  for (const [answer, reason] of [
    [[401, { error: 'not_signed_in' }], 'signed_out'],
    [[403, { error: 'not_allowed' }], 'not_allowed'],
    [[409, { error: 'not_waiting' }], 'not_waiting'],
    [[409, { error: 'account_exists' }], 'account_exists'],
    [[400, { error: 'rejected' }], 'failed'],
    [[502, { error: 'failed' }], 'failed'],
    [[401, { message: 'Invalid JWT' }], 'signed_out'],
    [[200, { email: 'dentist@example.com' }], 'failed'],
    [new TypeError('Failed to fetch'), 'offline'],
  ]) {
    const failing = fakeFetch(answer);
    assert.deepEqual(await createApi(config, failing.fetchImpl).approveRequest(session, 'r1'), { ok: false, reason });
  }
});
