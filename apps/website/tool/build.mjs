// Builds the site for a host: copies the pages into dist/ and writes dist/js/config.js from the
// host's environment variables, so that the server's address, its public key and our contact
// address never live in the repository.
//
//   SUPABASE_URL        https://<project-ref>.supabase.co
//   SUPABASE_ANON_KEY   the project's publishable key (sb_publishable_...) or its older anon key
//   SUPPORT_EMAIL       the address the privacy notice gives for questions and deletion
//
// The names are those of the app's env.json. Set all three or none: with none the site is built
// as "coming soon" (no request form, admin panel not connected); with some missing the build
// stops, because a half-connected site is a mistake. A secret key is refused outright: whatever
// is written here is public.
//
// Run: node tool/build.mjs            (Vercel runs it as the build command, see vercel.json)

import { cp, mkdir, rm, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

/** Everything a visitor's browser may ask for. Tools, tests and this README stay out of dist/. */
export const PUBLISHED = [
  'index.html',
  'privacy.html',
  'admin.html',
  '404.html',
  'styles.css',
  'forms.css',
  'favicon.svg',
  'robots.txt',
  'images',
  'js',
];

export class BuildError extends Error {}

/** The role inside a JWT-shaped key, or '' when it is not one. */
function jwtRole(key) {
  const parts = key.split('.');
  if (parts.length !== 3) return '';
  try {
    const payload = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
    return typeof payload.role === 'string' ? payload.role : '';
  } catch {
    return '';
  }
}

/**
 * Reads and checks the three settings. Returns the config object for js/config.js (all empty when
 * none is set). Throws BuildError with a sentence the owner can act on.
 */
export function readSettings(env) {
  const url = (env.SUPABASE_URL ?? '').trim().replace(/\/+$/, '');
  const key = (env.SUPABASE_ANON_KEY ?? env.SUPABASE_PUBLISHABLE_KEY ?? '').trim();
  const email = (env.SUPPORT_EMAIL ?? '').trim();

  const given = [url, key, email].filter(Boolean).length;
  if (given === 0) return { supabaseUrl: '', supabaseKey: '', contactEmail: '' };
  if (given < 3) {
    const missing = [
      !url && 'SUPABASE_URL',
      !key && 'SUPABASE_ANON_KEY',
      !email && 'SUPPORT_EMAIL',
    ].filter(Boolean);
    throw new BuildError(`Set all three settings or none. Missing: ${missing.join(', ')}.`);
  }

  let parsed;
  try {
    parsed = new URL(url);
  } catch {
    throw new BuildError('SUPABASE_URL is not an address. It looks like https://<project-ref>.supabase.co');
  }
  const local = parsed.hostname === '127.0.0.1' || parsed.hostname === 'localhost';
  if (parsed.protocol !== 'https:' && !(local && parsed.protocol === 'http:')) {
    throw new BuildError('SUPABASE_URL must start with https://');
  }
  if (parsed.username || parsed.password || parsed.search || parsed.hash) {
    throw new BuildError('SUPABASE_URL must be the plain project address, with nothing after it.');
  }

  // Never a key that opens everything. The publishable key and the anon key are made to be public.
  if (key.startsWith('sb_secret_') || jwtRole(key) === 'service_role') {
    throw new BuildError(
      'SUPABASE_ANON_KEY holds a secret (service role) key. Everything in this site is public: ' +
        'put the publishable or anon key there, and change the secret key now, since it has been typed here.',
    );
  }
  const publishable = key.startsWith('sb_publishable_');
  if (!publishable && jwtRole(key) !== 'anon') {
    throw new BuildError('SUPABASE_ANON_KEY is neither a publishable key (sb_publishable_...) nor an anon key.');
  }

  if (!/^[^\s@<>"']+@[^\s@<>"']+\.[^\s@<>"']+$/.test(email)) {
    throw new BuildError('SUPPORT_EMAIL is not an email address.');
  }
  return { supabaseUrl: url, supabaseKey: key, contactEmail: email };
}

export function configSource(settings) {
  return (
    '// Written by tool/build.mjs from the host\'s environment variables. Do not edit: build again.\n' +
    `export const config = Object.freeze(${JSON.stringify(settings, null, 2)});\n`
  );
}

/** Builds `source` (the website folder) into `out`. Returns the settings written. */
export async function build({ source, out, env }) {
  const settings = readSettings(env);
  await rm(out, { recursive: true, force: true });
  await mkdir(out, { recursive: true });
  for (const name of PUBLISHED) {
    await cp(path.join(source, name), path.join(out, name), { recursive: true });
  }
  await writeFile(path.join(out, 'js', 'config.js'), configSource(settings));
  return settings;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const source = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  try {
    const settings = await build({ source, out: path.join(source, 'dist'), env: process.env });
    console.log(
      settings.supabaseUrl
        ? 'Built dist/ with the request form and the admin panel connected.'
        : 'Built dist/ as "coming soon": SUPABASE_URL, SUPABASE_ANON_KEY and SUPPORT_EMAIL are not set.',
    );
  } catch (error) {
    if (!(error instanceof BuildError)) throw error;
    console.error(`Build stopped: ${error.message}`);
    process.exit(1);
  }
}
