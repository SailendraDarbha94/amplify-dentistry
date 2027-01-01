// The request form and the admin panel in a real browser, from a visitor's request to the account's
// password on the admin's screen, against the preview's stand-in server (tool/preview.mjs). It
// also checks what only a browser can: that the pages' own security policy blocks nothing they
// need, that nothing a visitor typed is treated as HTML, and that the pages fit a 360px phone.
//
// Needs Chrome. Run: node --test tests/browser/flow.browser.mjs
// Set PICTURES=<folder> to save screenshots of each step there.

import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { PREVIEW_ADMIN, PREVIEW_CLINIC, startPreview } from '../../tool/preview.mjs';
import { launch } from './chrome.mjs';

const PICTURES = process.env.PICTURES;
let page;
let site;
let closed;

/** Script that types into a field the way a person does, as far as the page can tell. */
const type = (id, value) =>
  `(() => { const f = document.getElementById(${JSON.stringify(id)}); f.value = ${JSON.stringify(value)}; f.dispatchEvent(new Event('input', { bubbles: true })); })()`;
const click = (selector) => `document.querySelector(${JSON.stringify(selector)}).click()`;
const text = (selector) => `document.querySelector(${JSON.stringify(selector)})?.textContent ?? null`;
const shown = (selector) =>
  `(() => { const e = document.querySelector(${JSON.stringify(selector)}); return Boolean(e) && e.getClientRects().length > 0; })()`;
const cardOf = (email) => `[...document.querySelectorAll('.request-card')].find((c) => c.querySelector('.email').textContent === ${JSON.stringify(email)})`;
const clickIn = (email, label) =>
  `[...${cardOf(email)}.querySelectorAll('button')].find((b) => b.textContent === ${JSON.stringify(label)}).click()`;

async function picture(name, options) {
  if (!PICTURES) return;
  await mkdir(PICTURES, { recursive: true });
  await page.picture(path.join(PICTURES, `${name}.png`), options);
}

/**
 * Script errors and anything the security policy refused. Not a request that got an answer like
 * 400 or 409 (the tests ask for those on purpose), and not the font's stylesheet, which comes
 * from Google and cannot be fetched on a machine with no internet.
 */
const ours = (complaints) => complaints.filter((c) => !c.startsWith('Failed to load resource'));

before(async () => {
  page = await launch();
  site = await startPreview({ port: 0 });
  closed = await startPreview({ port: 0, connected: false });
});

after(async () => {
  await page?.close();
  await site?.close();
  await closed?.close();
});

test('built with no settings, the site is what it was: coming soon, no form, panel not connected', async () => {
  await page.size(1280, 900);
  await page.goto(`${closed.url}/`);
  assert.equal(await page.run(shown('.soon')), true);
  assert.equal(await page.run(shown('#request')), false);
  assert.equal(await page.run(shown('a[href="#request"]')), false);
  await page.goto(`${closed.url}/admin`);
  assert.equal(await page.run(shown('#admin-closed')), true);
  assert.equal(await page.run(shown('#admin-signin')), false);
  assert.deepEqual(ours(page.complaints), []);
});

test('a visitor sends a request, and sees what is wrong first', async () => {
  await page.size(1280, 900);
  await page.goto(`${site.url}/`);
  await page.until(shown('#request'), 'the request section');
  assert.equal(await page.run(shown('.soon')), false);
  assert.equal(await page.run(text('.top a.button')), 'Request an account');
  const before = site.backend.requests.length;

  // Nothing typed: both fields say so and nothing is sent.
  await page.run(click('#request-form button[type="submit"]'));
  assert.equal(await page.run(text('#request-email-error')), 'Enter your email address.');
  assert.equal(await page.run(text('#request-clinic-error')), 'Enter the name of your clinic.');
  await picture('02-request-form-errors', { whole: false });

  await page.run(type('request-email', 'not-an-address'));
  await page.run(type('request-clinic', 'Riverside Dental'));
  await page.run(click('#request-form button[type="submit"]'));
  assert.equal(await page.run(text('#request-email-error')), 'That does not look like an email address.');
  assert.equal(await page.run(shown('#request-clinic-error')), false);
  assert.equal(site.backend.requests.length, before);

  await page.run(`document.getElementById('request').scrollIntoView({ behavior: 'instant' })`);
  await page.run(type('request-email', '  Dr.Anand@Example.com '));
  await page.run(type('request-clinic', '  Riverside   Dental '));
  // Correcting a field takes its complaint away.
  assert.equal(await page.run(shown('#request-email-error')), false);
  await picture('01-request-form', { whole: false });
  await page.run(click('#request-form button[type="submit"]'));
  await page.until(shown('#request-done'), 'the thank-you');
  assert.equal(await page.run(text('#request-done-email')), 'dr.anand@example.com');
  assert.equal(await page.run(text('#request-done-clinic')), 'Riverside Dental');
  assert.equal(await page.run(shown('#request-form')), false);
  await picture('03-request-sent', { whole: false });

  const stored = site.backend.requests.at(-1);
  assert.equal(site.backend.requests.length, before + 1);
  assert.deepEqual([stored.email, stored.clinic_name, stored.status], ['dr.anand@example.com', 'Riverside Dental', 'pending']);
  assert.deepEqual(ours(page.complaints), []);
});

test('a script that fills every field is thanked and nothing is sent', async () => {
  await page.goto(`${site.url}/`);
  await page.until(shown('#request'), 'the request section');
  const before = site.backend.requests.length;
  await page.run(type('request-email', 'bot@example.com'));
  await page.run(type('request-clinic', 'Bot Clinic'));
  await page.run(type('request-website', 'http://spam.example'));
  await page.run(click('#request-form button[type="submit"]'));
  await page.until(shown('#request-done'), 'the thank-you');
  assert.equal(site.backend.requests.length, before);
});

test('when the server is taking no more requests, the form says so and keeps what was typed', async () => {
  const quota = Array.from({ length: 30 }, (_, i) => ({
    id: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`, email: `quota${i}@example.com`,
    clinic_name: 'Quota', status: 'declined', created_at: new Date().toISOString(), decided_at: new Date().toISOString(),
  }));
  site.backend.requests.push(...quota);
  try {
    await page.goto(`${site.url}/`);
    await page.until(shown('#request'), 'the request section');
    await page.run(type('request-email', 'later@example.com'));
    await page.run(type('request-clinic', 'Later Dental'));
    await page.run(click('#request-form button[type="submit"]'));
    await page.until(`(${text('#request-status')}).includes('try again in an hour')`, 'the busy message');
    assert.equal(await page.run(`document.getElementById('request-email').value`), 'later@example.com');
    assert.equal(await page.run(shown('#request-done')), false);
  } finally {
    site.backend.requests.splice(site.backend.requests.length - quota.length, quota.length);
  }
});

test('the pages fit a 360px phone', async () => {
  await page.size(360, 800);
  for (const address of ['/', '/privacy', '/admin']) {
    await page.goto(`${site.url}${address}`);
    await page.until(address === '/' ? shown('#request') : 'true');
    const width = await page.run('document.documentElement.scrollWidth');
    assert.ok(width <= 360, `${address} is ${width}px wide on a 360px screen`);
  }
  await page.goto(`${site.url}/`);
  await page.until(shown('#request'));
  // The name and the button in the header sit side by side, with room between them.
  const [nameEnds, buttonStarts] = await page.run(
    `[document.querySelector('.top .brand').getBoundingClientRect().right, document.querySelector('.top a.button').getBoundingClientRect().left]`);
  assert.ok(nameEnds + 6 <= buttonStarts, `the header's name ends at ${nameEnds}px and its button starts at ${buttonStarts}px`);
  await picture('04-home-phone', { whole: false });
  await page.run(`document.getElementById('request').scrollIntoView({ behavior: 'instant' })`);
  await picture('04-request-form-phone', { whole: false });
  await page.size(1280, 900);
});

test('the security policy lets the pages reach their own server and nothing else', async () => {
  await page.goto(`${site.url}/privacy`);
  const seen = page.complaints.length;
  const outcome = await page.run(`fetch('https://example.org/collect', { method: 'POST', body: 'x' }).then(() => 'sent', () => 'refused')`);
  assert.equal(outcome, 'refused');
  // The browser reports a refusal more than once, and not all at the same moment.
  await new Promise((resolve) => setTimeout(resolve, 200));
  const refused = page.complaints.splice(seen).filter((c) => c.includes('Content Security Policy'));
  assert.ok(refused.some((c) => c.includes('connect-src')), 'the policy, not the missing internet, must be what refused it');
});

test('the privacy notice gives our contact address', async () => {
  await page.goto(`${site.url}/privacy`);
  await page.until(`document.querySelector('[data-contact-email]').getAttribute('href') !== null`, 'the contact link');
  assert.equal(await page.run(`document.querySelector('[data-contact-email]').getAttribute('href')`), 'mailto:hello@example.com');
  assert.equal(await page.run(text('[data-contact-email]')), 'hello@example.com');
  await picture('05-privacy-notice');
  assert.deepEqual(ours(page.complaints), []);
});

test('only the administrator gets into the panel', async () => {
  await page.goto(`${site.url}/admin`);
  await page.until(shown('#admin-signin'), 'the sign-in form');
  assert.equal(await page.run(shown('#admin-panel')), false);
  await picture('06-admin-sign-in', { whole: false });

  await page.run(type('admin-email', PREVIEW_ADMIN.email));
  await page.run(type('admin-password', 'wrong password'));
  await page.run(click('#admin-signin button[type="submit"]'));
  await page.until(`(${text('#admin-signin-status')}).includes('do not match')`, 'the wrong-password message');

  // A clinic's own account signs in at the server but is no administrator.
  await page.run(type('admin-email', PREVIEW_CLINIC.email));
  await page.run(type('admin-password', PREVIEW_CLINIC.password));
  await page.run(click('#admin-signin button[type="submit"]'));
  await page.until(`(${text('#admin-signin-status')}).includes('cannot manage')`, 'the not-an-admin message');
  assert.equal(await page.run(shown('#admin-panel')), false);
  assert.equal(await page.run(`document.querySelectorAll('.request-card').length`), 0);
});

test('the administrator approves, declines and signs out', async () => {
  // A name written to break the page, and a second request from an address that gets an account.
  site.backend.requests.push({
    id: '11111111-2222-4333-8444-555555555555', email: 'mallory@example.com',
    clinic_name: '<img src=x onerror="document.title=\'broken\'"><b>Bold</b> Dental', status: 'pending',
    created_at: new Date().toISOString(), decided_at: null,
  });

  await page.goto(`${site.url}/admin`);
  await page.allowClipboard(site.url);
  await page.until(shown('#admin-signin'), 'the sign-in form');
  await page.run(type('admin-email', PREVIEW_ADMIN.email));
  await page.run(type('admin-password', PREVIEW_ADMIN.password));
  await page.run(click('#admin-signin button[type="submit"]'));
  await page.until(shown('#admin-panel'), 'the panel');
  await page.until(`document.querySelectorAll('#admin-waiting .request-card').length >= 4`, 'the waiting list');
  assert.equal(await page.run(text('#admin-who')), PREVIEW_ADMIN.email);
  assert.equal(await page.run(`document.getElementById('admin-password').value`), '');
  // The oldest waiting request is first.
  assert.equal(await page.run(text('#admin-waiting .request-card .email')), 'dr.meera@example.com');
  await picture('07-admin-waiting-list');

  // What a visitor typed is text, whatever it looks like.
  assert.equal(await page.run(`${cardOf('mallory@example.com')}.querySelector('h3').textContent`),
    '<img src=x onerror="document.title=\'broken\'"><b>Bold</b> Dental');
  assert.equal(await page.run(`document.querySelectorAll('.request-card img, .request-card b').length`), 0);
  assert.equal(await page.run('document.title'), 'Account requests | Amplify Dentistry');

  // Approve: a second tap, then the address and the password, once.
  await page.run(clickIn('dr.meera@example.com', 'Approve'));
  assert.equal(await page.run(`${cardOf('dr.meera@example.com')}.querySelector('.ask').textContent`),
    'Create an account for dr.meera@example.com?');
  await picture('08-admin-confirm-approve', { whole: false });
  await page.run(clickIn('dr.meera@example.com', 'Cancel'));
  assert.equal(site.backend.accounts.size, 0);
  await page.run(clickIn('dr.meera@example.com', 'Approve'));
  await page.run(clickIn('dr.meera@example.com', 'Create account'));
  await page.until(`document.getElementById('admin-credentials').open`, 'the credentials box');
  assert.equal(await page.run(text('#admin-credentials-email')), 'dr.meera@example.com');
  assert.equal(await page.run(text('#admin-credentials-clinic')), 'Lakeside Dental Care');
  const password = await page.run(text('#admin-credentials-password'));
  assert.match(password, /^\S{12,}$/);
  await picture('09-admin-account-created', { whole: false });

  await page.run(click('#admin-credentials-copy'));
  await page.until(`(${text('#admin-credentials-status')}) !== ''`, 'the copy result');
  if ((await page.run(text('#admin-credentials-status'))) === 'Copied.') {
    assert.equal(await page.run('navigator.clipboard.readText()'),
      `Email address: dr.meera@example.com\nTemporary password: ${password}`);
  }

  // Closed: the password is gone from the page, and the request is among the decided ones.
  await page.run(click('#admin-credentials-close'));
  await page.until(`!document.getElementById('admin-credentials').open`, 'the box to close');
  await page.until(`(${text('#admin-message')}).includes('Account created for dr.meera@example.com')`, 'the note');
  assert.equal(await page.run(`document.documentElement.innerHTML.includes(${JSON.stringify(password)})`), false);
  await page.until(`${cardOf('dr.meera@example.com')}?.closest('#admin-decided') !== null && ${cardOf('dr.meera@example.com')} !== undefined`, 'the approved card');
  assert.match(await page.run(`${cardOf('dr.meera@example.com')}.querySelector('.badge').textContent`), /^Approved on /);

  // The same address asks again: marked, and approving changes nothing.
  site.backend.requests.push({
    id: '99999999-2222-4333-8444-555555555555', email: 'dr.meera@example.com', clinic_name: 'Lakeside Dental Care',
    status: 'pending', created_at: new Date().toISOString(), decided_at: null,
  });
  await page.run(click('#admin-refresh'));
  await page.until(`document.querySelector('#admin-waiting .badge.warn') !== null`, 'the has-an-account mark');
  await page.run(`[...document.querySelectorAll('#admin-waiting .request-card')].find((c) => c.querySelector('.badge.warn')).querySelector('button').click()`);
  await page.run(`[...document.querySelectorAll('#admin-waiting .request-card')].find((c) => c.querySelector('.badge.warn')).querySelector('button').click()`);
  await page.until(`(${text('#admin-message')}).includes('already has an account')`, 'the already-has-an-account message');
  assert.equal(await page.run(`document.getElementById('admin-credentials').open`), false);

  // Decline: a second tap too.
  await page.run(clickIn('mallory@example.com', 'Decline'));
  await page.run(clickIn('mallory@example.com', 'Decline'));
  await page.until(`(${text('#admin-message')}).includes('Declined the request from mallory@example.com')`, 'the decline note');
  await page.until(`${cardOf('mallory@example.com')}?.closest('#admin-decided') !== null && ${cardOf('mallory@example.com')} !== undefined`, 'the declined card');
  assert.equal(site.backend.requests.find((r) => r.email === 'mallory@example.com').status, 'declined');
  await picture('10-admin-after-decisions');

  // Sign out: the list is gone from the page.
  await page.run(click('#admin-signout'));
  await page.until(shown('#admin-signin'), 'the sign-in form again');
  assert.equal(await page.run(`document.querySelectorAll('.request-card').length`), 0);
  assert.equal(await page.run(shown('#admin-panel')), false);
  assert.deepEqual(ours(page.complaints), []);
});
