import assert from 'node:assert/strict';
import { test } from 'node:test';
import { checkRequest, cleanClinicName, cleanEmail } from '../js/validate.js';

test('what was typed is cleaned the way the server stores it', () => {
  assert.equal(cleanEmail('  Dentist@Example.COM '), 'dentist@example.com');
  assert.equal(cleanClinicName('  Lakeside   Dental\t Care \n'), 'Lakeside Dental Care');
  assert.equal(cleanEmail(undefined), '');
  assert.equal(cleanClinicName(null), '');
});

test('a request in shape passes with its cleaned values', () => {
  const checked = checkRequest({ email: ' Dentist@Example.com', clinicName: 'Lakeside  Dental Care' });
  assert.deepEqual(checked, {
    ok: true, email: 'dentist@example.com', clinicName: 'Lakeside Dental Care', errors: {},
  });
  // Any script, and the shortest and longest names the server takes.
  assert.equal(checkRequest({ email: 'a@b.co', clinicName: 'దంత వైద్యశాల' }).ok, true);
  assert.equal(checkRequest({ email: 'a@b.co', clinicName: 'AB' }).ok, true);
  assert.equal(checkRequest({ email: 'a@b.co', clinicName: 'n'.repeat(120) }).ok, true);
  assert.equal(checkRequest({ email: 'first.last+tag@sub.example.co.in', clinicName: 'AB' }).ok, true);
});

// The same addresses and names supabase/tests/smoke_account_requests.sql sends to the server.
test('what the server refuses, the form refuses first', () => {
  for (const email of ['no-at-sign', 'two@@example.com', 'a@b', 'spaces in@example.com',
    '<script>@example.com', 'a@example.com, b@example.com', `${'x'.repeat(65)}@example.com`]) {
    const checked = checkRequest({ email, clinicName: 'Some Clinic' });
    assert.equal(checked.ok, false, email);
    assert.equal(checked.errors.email, 'That does not look like an email address.', email);
    assert.equal(checked.errors.clinicName, undefined);
  }
  for (const clinicName of ['x', 'n'.repeat(121), 'Two\u0007Lines']) {
    const checked = checkRequest({ email: 'third@example.com', clinicName });
    assert.equal(checked.ok, false, clinicName);
    assert.ok(checked.errors.clinicName);
    assert.equal(checked.errors.email, undefined);
  }
});

test('an empty field is asked for by name', () => {
  const checked = checkRequest({ email: '  ', clinicName: '' });
  assert.equal(checked.ok, false);
  assert.equal(checked.errors.email, 'Enter your email address.');
  assert.equal(checked.errors.clinicName, 'Enter the name of your clinic.');
});

test('a name is measured in characters, not in the units a string is made of', () => {
  // 120 characters that each take two units: within the limit.
  assert.equal(checkRequest({ email: 'a@b.co', clinicName: '𝔻'.repeat(120) }).ok, true);
  assert.equal(checkRequest({ email: 'a@b.co', clinicName: '𝔻'.repeat(121) }).ok, false);
});
