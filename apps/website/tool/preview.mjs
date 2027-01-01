// Local preview: builds the site into a temporary folder and serves it together with a stand-in
// for the server, so the request form and the admin panel can be tried with no Supabase project.
// The stand-in keeps its requests in memory, answers with the same status codes and error codes
// as the real RPCs and the account-approve function, and forgets everything when it stops. The
// pages are served with the headers of vercel.json, so a script or request the security policy
// would block on the real site is blocked here too.
//
// Run: node tool/preview.mjs [port]        then open the address it prints
// The two sign-ins below exist only in this stand-in.

import { randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkRequest } from '../js/validate.js';
import { build } from './build.mjs';

const SITE = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

export const PREVIEW_ADMIN = { email: 'admin@example.com', password: 'preview-admin-password' };
export const PREVIEW_CLINIC = { email: 'clinic@example.com', password: 'preview-clinic-password' };
/** An anon key in shape only: its signature is the word "preview". */
const PREVIEW_KEY = `${Buffer.from('{"alg":"none"}').toString('base64url')}.${
  Buffer.from('{"role":"anon"}').toString('base64url')
}.preview`;

const TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.txt': 'text/plain; charset=utf-8',
  '.png': 'image/png',
};

/** The stand-in server's memory. `now` is a function so tests can move the clock. */
export function createFakeBackend({ now = () => Date.now(), seed = true } = {}) {
  const requests = [];
  const accounts = new Set();
  const tokens = new Map();
  const add = (email, clinicName, minutesAgo, status = 'pending') => {
    const created = new Date(now() - minutesAgo * 60_000).toISOString();
    requests.push({
      id: randomUUID(), email, clinic_name: clinicName, status, created_at: created,
      decided_at: status === 'pending' ? null : new Date(now() - (minutesAgo - 5) * 60_000).toISOString(),
    });
  };
  if (seed) {
    add('dr.meera@example.com', 'Lakeside Dental Care', 60 * 26);
    add('frontdesk@example.org', 'Hilltop Family Dentistry', 60 * 3);
    add('someone@example.net', 'Test Test', 60 * 50, 'declined');
  }

  const json = (status, body) => ({ status, body });
  const pgError = (status, code, message) => json(status, { code, message, details: null, hint: null });
  const caller = (headers) => tokens.get((headers.authorization ?? '').replace(/^Bearer /, '')) ?? null;
  const waiting = (id) => requests.find((r) => r.id === id && r.status === 'pending');
  /** What the database's API answers to a call the caller may not make. */
  const refuse = (who) => (who ? pgError(403, '42501', 'account requests are for a platform admin')
    : pgError(401, '42501', 'permission denied for function'));

  const routes = {
    'POST /auth/v1/token': (body) => {
      const known = [PREVIEW_ADMIN, PREVIEW_CLINIC].find(
        (a) => a.email === String(body.email ?? '').toLowerCase() && a.password === body.password);
      if (!known) return json(400, { error_code: 'invalid_credentials', msg: 'Invalid login credentials' });
      const token = randomBytes(24).toString('base64url');
      tokens.set(token, { email: known.email, admin: known === PREVIEW_ADMIN });
      return json(200, { access_token: token, token_type: 'bearer', expires_in: 3600, user: { email: known.email } });
    },
    'POST /auth/v1/logout': (_body, headers) => {
      tokens.delete((headers.authorization ?? '').replace(/^Bearer /, ''));
      return json(204, null);
    },
    'POST /rest/v1/rpc/request_account': (body) => {
      const checked = checkRequest({ email: body.p_email, clinicName: body.p_clinic_name });
      if (!checked.ok) return pgError(400, '22023', 'not in shape');
      if (requests.some((r) => r.email === checked.email && r.status === 'pending')) return json(204, null);
      const hourAgo = now() - 3_600_000;
      if (requests.filter((r) => Date.parse(r.created_at) > hourAgo).length >= 30) {
        return pgError(400, 'AR001', 'too many requests at the moment');
      }
      requests.push({
        id: randomUUID(), email: checked.email, clinic_name: checked.clinicName, status: 'pending',
        created_at: new Date(now()).toISOString(), decided_at: null,
      });
      return json(204, null);
    },
    'POST /rest/v1/rpc/is_platform_admin': (_body, headers) => {
      const who = caller(headers);
      return who ? json(200, who.admin) : refuse(who);
    },
    'POST /rest/v1/rpc/list_account_requests': (_body, headers) => {
      const who = caller(headers);
      if (!who?.admin) return refuse(who);
      const rows = requests.map((r) => ({ ...r, has_account: accounts.has(r.email) }));
      const open = rows.filter((r) => r.status === 'pending').sort((a, b) => a.created_at.localeCompare(b.created_at));
      const done = rows.filter((r) => r.status !== 'pending').sort((a, b) => b.decided_at.localeCompare(a.decided_at));
      return json(200, [...open, ...done]);
    },
    'POST /rest/v1/rpc/decline_account_request': (body, headers) => {
      const who = caller(headers);
      if (!who?.admin) return refuse(who);
      const request = waiting(body.p_request);
      if (request) Object.assign(request, { status: 'declined', decided_at: new Date(now()).toISOString() });
      return json(200, Boolean(request));
    },
    'POST /functions/v1/account-approve': (body, headers) => {
      const who = caller(headers);
      if (!who) return json(401, { error: 'not_signed_in' });
      if (!who.admin) return json(403, { error: 'not_allowed' });
      const request = waiting(body.requestId);
      if (!request) return json(409, { error: 'not_waiting' });
      if (accounts.has(request.email)) return json(409, { error: 'account_exists' });
      accounts.add(request.email);
      Object.assign(request, { status: 'approved', decided_at: new Date(now()).toISOString() });
      const group = () => randomBytes(3).toString('base64url').replace(/[-_]/g, 'x');
      return json(200, { email: request.email, temporaryPassword: `Pv${group()}-${group()}-${group()}` });
    },
  };

  return {
    requests,
    accounts,
    /** Answers one call: { status, body }, or null when the path is not the stand-in's. */
    handle(method, pathname, headers, body) {
      const route = routes[`${method} ${pathname}`];
      return route ? route(body ?? {}, headers) : null;
    },
  };
}

/** The headers vercel.json sets for a path, so the preview enforces the same policy. */
async function hostHeaders() {
  const rules = JSON.parse(await readFile(path.join(SITE, 'vercel.json'), 'utf8')).headers ?? [];
  const compiled = rules.map((rule) => ({
    test: new RegExp(`^${rule.source}$`),
    headers: rule.headers,
  }));
  return (pathname) => {
    const out = {};
    for (const rule of compiled) {
      if (rule.test.test(pathname)) for (const h of rule.headers) out[h.key] = h.value;
    }
    return out;
  };
}

/**
 * Starts the preview. Resolves with { url, backend, close }. Port 0 picks a free one.
 * `connected: false` builds the site with no settings, as the repository has it ("coming soon").
 */
export async function startPreview({ port = 4173, connected = true, backend = createFakeBackend() } = {}) {
  const out = await mkdtemp(path.join(os.tmpdir(), 'ampdent-website-'));
  const headersFor = await hostHeaders();
  const server = http.createServer();
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(port, '127.0.0.1', resolve);
  });
  const url = `http://127.0.0.1:${server.address().port}`;
  await build({
    source: SITE,
    out,
    env: connected
      ? { SUPABASE_URL: `${url}/_fake`, SUPABASE_ANON_KEY: PREVIEW_KEY, SUPPORT_EMAIL: 'hello@example.com' }
      : {},
  });

  server.on('request', async (req, res) => {
    const { pathname } = new URL(req.url, url);
    try {
      if (pathname.startsWith('/_fake/')) {
        const chunks = [];
        for await (const chunk of req) chunks.push(chunk);
        let body = {};
        try {
          body = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
        } catch {
          body = {};
        }
        const answer = backend.handle(req.method, pathname.slice('/_fake'.length), req.headers, body) ??
          { status: 404, body: { message: 'not part of the stand-in' } };
        res.writeHead(answer.status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
        res.end(answer.body === null ? '' : JSON.stringify(answer.body));
        return;
      }
      // Clean URLs, as vercel.json asks the host for: /privacy is privacy.html.
      let file = pathname === '/' ? '/index.html' : pathname;
      if (!path.extname(file)) file += '.html';
      const target = path.join(out, path.normalize(file));
      let status = 200;
      let bytes;
      try {
        if (!target.startsWith(out + path.sep)) throw new Error('outside the site');
        bytes = await readFile(target);
      } catch {
        status = 404;
        file = '/404.html';
        bytes = await readFile(path.join(out, '404.html'));
      }
      res.writeHead(status, { 'Content-Type': TYPES[path.extname(file)] ?? 'application/octet-stream', ...headersFor(pathname) });
      res.end(bytes);
    } catch {
      res.writeHead(500).end();
    }
  });

  return {
    url,
    backend,
    async close() {
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
      await rm(out, { recursive: true, force: true });
    },
  };
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const preview = await startPreview({ port: Number(process.argv[2]) || 4173 });
  console.log(`Site:         ${preview.url}`);
  console.log(`Admin panel:  ${preview.url}/admin`);
  console.log(`  admin:      ${PREVIEW_ADMIN.email} / ${PREVIEW_ADMIN.password}`);
  console.log(`  not admin:  ${PREVIEW_CLINIC.email} / ${PREVIEW_CLINIC.password}`);
  console.log('A stand-in server, in memory: nothing here reaches a real database. Ctrl+C stops it.');
}
