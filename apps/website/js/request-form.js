// The request form on the home page: check what was typed, send it, say what happened.
// Started by js/home.js once the site knows its server; until then the form is hidden in the HTML.

import { checkRequest } from './validate.js';

const FAILURES = {
  busy: 'We are getting a lot of requests right now. Please try again in an hour.',
  offline: 'We could not reach the server. Check your connection and try again.',
  invalid: 'Please check the email address and the clinic name, then send again.',
  failed: 'Something went wrong on our side. Please try again later.',
};

/** Shows `message` under a field, or clears it, and marks the field for screen readers. */
function showFieldError(input, box, message) {
  box.textContent = message ?? '';
  box.hidden = !message;
  if (message) input.setAttribute('aria-invalid', 'true');
  else input.removeAttribute('aria-invalid');
}

export function wireRequestForm(root, api) {
  const form = root.getElementById('request-form');
  if (!form) return;
  const email = root.getElementById('request-email');
  const clinic = root.getElementById('request-clinic');
  const trap = root.getElementById('request-website');
  const emailError = root.getElementById('request-email-error');
  const clinicError = root.getElementById('request-clinic-error');
  const status = root.getElementById('request-status');
  const button = form.querySelector('button[type="submit"]');
  const done = root.getElementById('request-done');

  function finish(checked) {
    root.getElementById('request-done-email').textContent = checked.email;
    root.getElementById('request-done-clinic').textContent = checked.clinicName;
    form.hidden = true;
    done.hidden = false;
    done.focus();
  }

  // A complaint about a field goes away as soon as the field is corrected.
  email.addEventListener('input', () => showFieldError(email, emailError, null));
  clinic.addEventListener('input', () => showFieldError(clinic, clinicError, null));

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (button.disabled) return;
    status.textContent = '';
    const checked = checkRequest({ email: email.value, clinicName: clinic.value });
    showFieldError(email, emailError, checked.errors.email);
    showFieldError(clinic, clinicError, checked.errors.clinicName);
    if (!checked.ok) {
      (checked.errors.email ? email : clinic).focus();
      return;
    }
    // A field people never see: a script that fills every field is thanked and nothing is sent.
    if (trap.value) {
      finish(checked);
      return;
    }

    button.disabled = true;
    status.textContent = 'Sending…';
    const result = await api.requestAccount(checked.email, checked.clinicName);
    button.disabled = false;
    if (result.ok) {
      status.textContent = '';
      finish(checked);
    } else {
      status.textContent = FAILURES[result.reason] ?? FAILURES.failed;
    }
  });
}
