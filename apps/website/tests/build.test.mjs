import assert from 'node:assert/strict';
import { mkdtemp, readdir, readFile, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { build, BuildError, configSource, PUBLISHED, readSettings } from '../tool/build.mjs';
import { config as committedConfig } from '../js/config.js';

const SITE = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

/** A key shaped like Supabase's older JWT keys, with the role given. Signed by nobody. */
function jwtKey(role) {
  const part = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
  return `${part({ alg: 'HS256', typ: 'JWT' })}.${part({ iss: 'supabase', role })}.signature`;
}

const good = {
  SUPABASE_URL: 'https://project.supabase.co',
  SUPABASE_ANON_KEY: 'sb_publishable_example',
  SUPPORT_EMAIL: 'hello@example.com',
};

function stops(env, pattern) {
  assert.throws(() => readSettings(env), (error) => {
    assert.ok(error instanceof BuildError, 'a BuildError, so the build prints a sentence and not a stack');
    assert.match(error.message, pattern);
    return true;
  });
}

test('the repository itself holds no server address, key or contact address', () => {
  assert.deepEqual({ ...committedConfig }, { supabaseUrl: '', supabaseKey: '', contactEmail: '' });
});

test('with no settings the site is built closed', () => {
  assert.deepEqual(readSettings({}), { supabaseUrl: '', supabaseKey: '', contactEmail: '' });
  assert.deepEqual(readSettings({ SUPABASE_URL: '  ', SUPABASE_ANON_KEY: '', SUPPORT_EMAIL: '' }),
    { supabaseUrl: '', supabaseKey: '', contactEmail: '' });
});

test('all three settings connect the site', () => {
  assert.deepEqual(readSettings(good), {
    supabaseUrl: 'https://project.supabase.co', supabaseKey: 'sb_publishable_example', contactEmail: 'hello@example.com',
  });
  // An older anon key, a trailing slash, spaces around a pasted value, and the other key name.
  const anon = jwtKey('anon');
  assert.equal(readSettings({ ...good, SUPABASE_ANON_KEY: ` ${anon}\n` }).supabaseKey, anon);
  assert.equal(readSettings({ ...good, SUPABASE_URL: 'https://project.supabase.co/' }).supabaseUrl, 'https://project.supabase.co');
  const renamed = { SUPABASE_URL: good.SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_other', SUPPORT_EMAIL: good.SUPPORT_EMAIL };
  assert.equal(readSettings(renamed).supabaseKey, 'sb_publishable_other');
  // The local preview and a local Supabase stack.
  assert.equal(readSettings({ ...good, SUPABASE_URL: 'http://127.0.0.1:54321' }).supabaseUrl, 'http://127.0.0.1:54321');
});

test('a half-set site stops the build and names what is missing', () => {
  stops({ SUPABASE_URL: good.SUPABASE_URL }, /Missing: SUPABASE_ANON_KEY, SUPPORT_EMAIL\./);
  stops({ ...good, SUPPORT_EMAIL: '' }, /Missing: SUPPORT_EMAIL\./);
  stops({ SUPPORT_EMAIL: good.SUPPORT_EMAIL }, /Missing: SUPABASE_URL, SUPABASE_ANON_KEY\./);
});

test('a secret key never reaches the public files', () => {
  stops({ ...good, SUPABASE_ANON_KEY: 'sb_secret_example' }, /secret \(service role\) key/);
  stops({ ...good, SUPABASE_ANON_KEY: jwtKey('service_role') }, /secret \(service role\) key/);
  // Nor anything that is not one of the two public kinds.
  stops({ ...good, SUPABASE_ANON_KEY: jwtKey('authenticated') }, /neither a publishable key/);
  stops({ ...good, SUPABASE_ANON_KEY: 'some-other-token' }, /neither a publishable key/);
});

test('the address and the contact address are checked', () => {
  stops({ ...good, SUPABASE_URL: 'project.supabase.co' }, /not an address/);
  stops({ ...good, SUPABASE_URL: 'http://project.supabase.co' }, /must start with https/);
  stops({ ...good, SUPABASE_URL: 'https://user:pw@project.supabase.co' }, /plain project address/);
  stops({ ...good, SUPABASE_URL: 'https://project.supabase.co/?x=1' }, /plain project address/);
  stops({ ...good, SUPPORT_EMAIL: 'not an address' }, /not an email address/);
  stops({ ...good, SUPPORT_EMAIL: 'a"onmouseover="x@example.com' }, /not an email address/);
});

test('the build publishes the pages and nothing else', async () => {
  const out = await mkdtemp(path.join(os.tmpdir(), 'site-build-'));
  try {
    const written = await build({ source: SITE, out, env: good });
    assert.deepEqual((await readdir(out)).sort(), [...PUBLISHED].sort());
    for (const kept of ['tool', 'tests', 'README.md', 'package.json', 'vercel.json']) {
      assert.ok(!PUBLISHED.includes(kept), `${kept} is not for visitors`);
    }
    // The built settings file is a module a browser can load, holding exactly what was set.
    const built = await import(`${pathToFileURL(path.join(out, 'js', 'config.js')).href}?built`);
    assert.deepEqual({ ...built.config }, written);
    assert.deepEqual(written, readSettings(good));
    assert.ok(Object.isFrozen(built.config));
    // Building again with no settings leaves nothing of the old ones behind.
    await build({ source: SITE, out, env: {} });
    const closed = await readFile(path.join(out, 'js', 'config.js'), 'utf8');
    assert.ok(!closed.includes('project.supabase.co') && !closed.includes('sb_publishable_example'));
  } finally {
    await rm(out, { recursive: true, force: true });
  }
});

test('a value cannot break out of the settings file', () => {
  const source = configSource({ supabaseUrl: 'https://x.supabase.co', supabaseKey: 'sb_publishable_"; alert(1); //', contactEmail: 'a@b.co' });
  assert.ok(source.includes('\\"; alert(1); //'), 'the quote is escaped, so the value stays one string');
});
