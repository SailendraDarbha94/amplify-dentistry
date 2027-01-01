// Checks on the pages as files: what the security header would refuse, what the scripts expect to
// find on each page, and what must stay out of search engines.

import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { PUBLISHED } from '../tool/build.mjs';

const SITE = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (name) => readFile(path.join(SITE, name), 'utf8');
const PAGES = ['index.html', 'privacy.html', 'admin.html', '404.html'];

const vercel = JSON.parse(await read('vercel.json'));
const headersFor = (source) =>
  Object.fromEntries((vercel.headers.find((h) => h.source === source)?.headers ?? []).map((h) => [h.key, h.value]));

test('every page is one the build publishes', async () => {
  const pages = (await readdir(SITE)).filter((name) => name.endsWith('.html')).sort();
  assert.deepEqual(pages, [...PAGES].sort());
  for (const page of PAGES) assert.ok(PUBLISHED.includes(page), page);
});

test('no page carries a script, handler or style of its own, which the security header refuses', async () => {
  for (const page of PAGES) {
    const html = await read(page);
    for (const tag of html.match(/<script\b[^>]*>/g) ?? []) {
      assert.match(tag, /\bsrc="js\/[a-z-]+\.js"/, `${page}: ${tag}`);
      assert.match(tag, /\btype="module"/, `${page}: ${tag}`);
    }
    assert.doesNotMatch(html, /<script\b[^>]*>\s*[^<\s]/, `${page}: a script with code in the page`);
    assert.doesNotMatch(html, /\son[a-z]+\s*=/i, `${page}: an inline event handler`);
    assert.doesNotMatch(html, /\sstyle\s*=/i, `${page}: an inline style`);
    assert.doesNotMatch(html, /<style\b/i, `${page}: a style block`);
    assert.doesNotMatch(html, /javascript:/i, `${page}: a javascript: link`);
  }
});

test('every file a page or a script asks for is published', async () => {
  for (const page of PAGES) {
    const html = await read(page);
    for (const [, target] of html.matchAll(/\b(?:href|src)="([^"#?]+)[^"]*"/g)) {
      if (/^(https?:|mailto:|\/$)/.test(target)) continue;
      const local = target.replace(/^\//, '');
      // Pages link to each other by their clean address (/privacy is privacy.html).
      const file = existsSync(path.join(SITE, local)) ? local : `${local}.html`;
      assert.ok(existsSync(path.join(SITE, file)), `${page} asks for ${target}`);
      assert.ok(PUBLISHED.includes(file.split('/')[0]), `${page} asks for ${target}, which is not published`);
    }
  }
  for (const script of (await readdir(path.join(SITE, 'js')))) {
    const source = await read(`js/${script}`);
    for (const [, target] of source.matchAll(/\bfrom '(\.[^']+)'/g)) {
      assert.ok(existsSync(path.join(SITE, 'js', target)), `js/${script} imports ${target}`);
    }
    assert.doesNotMatch(source, /\bfrom '(?!\.\/)/, `js/${script} imports something that is not in js/`);
  }
});

test('each script finds the elements it names on its page', async () => {
  const pairs = [['js/request-form.js', 'index.html'], ['js/admin-panel.js', 'admin.html']];
  for (const [script, page] of pairs) {
    const source = await read(script);
    const html = await read(page);
    const ids = new Set([
      ...[...source.matchAll(/getElementById\('([^']+)'\)/g)].map((m) => m[1]),
      ...[...source.matchAll(/\$\('([^']+)'\)/g)].map((m) => m[1]),
    ]);
    assert.ok(ids.size > 5, `${script} names its elements by id`);
    for (const id of ids) assert.ok(html.includes(`id="${id}"`), `${page} has no #${id}, which ${script} uses`);
  }
});

test('nothing a visitor typed is ever put on a page as HTML', async () => {
  for (const script of (await readdir(path.join(SITE, 'js')))) {
    const source = await read(`js/${script}`);
    assert.doesNotMatch(source, /innerHTML|outerHTML|insertAdjacentHTML|document\.write|\beval\(|new Function/, `js/${script}`);
    // The admin's session is kept in the page's memory only.
    assert.doesNotMatch(source, /localStorage|sessionStorage|document\.cookie|indexedDB/, `js/${script}`);
  }
});

test('the open and closed wording both exist, and the page starts closed', async () => {
  const html = await read('index.html');
  const open = html.match(/<[^>]*\bdata-requests-open\b[^>]*>/g) ?? [];
  const closed = html.match(/<[^>]*\bdata-requests-closed\b[^>]*>/g) ?? [];
  assert.ok(open.length >= 3 && closed.length >= 3);
  for (const tag of open) assert.match(tag, /\bhidden\b/, `shown before the settings are read: ${tag}`);
  for (const tag of closed) assert.doesNotMatch(tag, /\bhidden\b/, tag);
  assert.ok(html.includes('id="request"') && /<section[^>]*id="request"[^>]*data-requests-open[^>]*hidden/.test(html));
});

test('the admin panel stays out of search engines and out of caches', async () => {
  const admin = await read('admin.html');
  assert.match(admin, /<meta name="robots" content="noindex, nofollow">/);
  assert.match(await read('robots.txt'), /^Disallow: \/admin$/m);
  const headers = headersFor('/admin');
  assert.equal(headers['X-Robots-Tag'], 'noindex, nofollow');
  assert.equal(headers['Cache-Control'], 'no-store');
  assert.equal(headers['Referrer-Policy'], 'no-referrer');
  // No public page links to it.
  for (const page of ['index.html', 'privacy.html', '404.html']) {
    assert.doesNotMatch(await read(page), /href="\/?admin/, page);
  }
});

test('the host builds the site and sends the security header on every page', () => {
  assert.equal(vercel.buildCommand, 'node tool/build.mjs');
  assert.equal(vercel.outputDirectory, 'dist');
  assert.equal(vercel.framework, null);
  const headers = headersFor('/(.*)');
  assert.equal(headers['X-Frame-Options'], 'DENY');
  assert.equal(headers['X-Content-Type-Options'], 'nosniff');
  const policy = Object.fromEntries(
    headers['Content-Security-Policy'].split(';').map((part) => part.trim().split(/\s+/)).map(([name, ...rest]) => [name, rest]),
  );
  assert.deepEqual(policy['script-src'], ["'self'"]);
  assert.deepEqual(policy['connect-src'], ["'self'", 'https://*.supabase.co']);
  assert.deepEqual(policy['frame-ancestors'], ["'none'"]);
  assert.deepEqual(policy['object-src'], ["'none'"]);
  assert.deepEqual(policy['form-action'], ["'self'"]);
  for (const sources of Object.values(policy)) {
    assert.ok(!sources.includes("'unsafe-inline'") && !sources.includes("'unsafe-eval'") && !sources.includes('*'));
  }
});

test('no page gives a contact address, a server address or a key of its own', async () => {
  for (const name of [...PAGES, ...(await readdir(path.join(SITE, 'js'))).map((s) => `js/${s}`)]) {
    const text = await read(name);
    assert.doesNotMatch(text, /[a-z0-9]{20}\.supabase\.co/, `${name}: a project address`);
    assert.doesNotMatch(text, /sb_(publishable|secret)_[A-Za-z0-9]/, `${name}: a key`);
    assert.doesNotMatch(text, /eyJ[A-Za-z0-9_-]{10,}\./, `${name}: a key`);
    assert.doesNotMatch(text, /mailto:[^'"\s$]+@/, `${name}: a contact address written into the page`);
  }
});
