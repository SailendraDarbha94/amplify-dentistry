// The admin panel: sign in, read the account requests, approve or decline each one.
// Started by js/admin.js. The session lives in this page's memory only: closing or reloading the
// page signs out, and nothing is written to the browser's storage. Everything a visitor typed
// (the address, the clinic name) is put on the page as text, never as HTML.

const SIGN_IN_FAILURES = {
  wrong: 'That email address and password do not match an account.',
  too_many: 'Too many attempts. Wait a few minutes and try again.',
  offline: 'We could not reach the server. Check your connection and try again.',
  failed: 'Signing in did not work. Try again in a minute.',
};

const NOT_AN_ADMIN = 'This account cannot manage account requests.';
const SESSION_ENDED = 'Your session has ended. Sign in again.';

const ACTION_FAILURES = {
  not_waiting: 'That request had already been decided. The list is up to date now.',
  account_exists:
    'That email address already has an account, so nothing was changed. Decline the request once you have answered the person.',
  offline: 'We could not reach the server. Nothing was changed; try again.',
  failed: 'Something went wrong and the request is still waiting. Try again in a minute.',
};

const dateTime = new Intl.DateTimeFormat('en-IN', { dateStyle: 'medium', timeStyle: 'short' });

function when(iso) {
  const date = new Date(iso);
  return Number.isNaN(date.getTime()) ? '' : dateTime.format(date);
}

/** An element with a class and text; the text is never parsed as HTML. */
function el(doc, tag, className, text) {
  const node = doc.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function button(doc, className, label, onClick) {
  const node = el(doc, 'button', className, label);
  node.type = 'button';
  node.addEventListener('click', onClick);
  return node;
}

export function startAdminPanel(doc, api, win = globalThis) {
  const $ = (id) => doc.getElementById(id);
  const signInForm = $('admin-signin');
  const signInStatus = $('admin-signin-status');
  const panel = $('admin-panel');
  const message = $('admin-message');
  const dialog = $('admin-credentials');

  /** The signed-in admin: { accessToken, email, expiresAt }, or null. Memory only. */
  let session = null;

  // ------------------------------------------------------------------ session

  function showSignIn(note) {
    session = null;
    panel.hidden = true;
    $('admin-waiting').replaceChildren();
    $('admin-decided').replaceChildren();
    signInForm.hidden = false;
    signInStatus.textContent = note ?? '';
    $('admin-password').value = '';
  }

  /** What to do when a call says the caller may not make it. True when it was handled. */
  function lostAccess(reason) {
    if (reason === 'signed_out') {
      showSignIn(SESSION_ENDED);
      return true;
    }
    if (reason === 'not_allowed') {
      showSignIn(NOT_AN_ADMIN);
      return true;
    }
    return false;
  }

  function live() {
    if (session && Date.now() < session.expiresAt) return true;
    if (session) showSignIn(SESSION_ENDED);
    return false;
  }

  signInForm.addEventListener('submit', async (event) => {
    event.preventDefault();
    const submit = signInForm.querySelector('button[type="submit"]');
    if (submit.disabled) return;
    const email = $('admin-email').value.trim();
    const password = $('admin-password').value;
    if (!email || !password) {
      signInStatus.textContent = 'Enter the email address and the password.';
      return;
    }
    submit.disabled = true;
    signInStatus.textContent = 'Signing in…';
    const signedIn = await api.signIn(email, password);
    if (!signedIn.ok) {
      submit.disabled = false;
      signInStatus.textContent = SIGN_IN_FAILURES[signedIn.reason] ?? SIGN_IN_FAILURES.failed;
      return;
    }
    // A clinic's own account signs in just as well; only the server knows who is an admin.
    const asked = await api.isAdmin(signedIn.session);
    submit.disabled = false;
    if (!asked.ok || !asked.admin) {
      await api.signOut(signedIn.session);
      const reason = asked.ok ? null : asked.reason;
      showSignIn(reason === 'offline' || reason === 'failed' ? SIGN_IN_FAILURES[reason] : NOT_AN_ADMIN);
      return;
    }
    session = signedIn.session;
    signInForm.hidden = true;
    signInStatus.textContent = '';
    $('admin-password').value = '';
    $('admin-who').textContent = session.email;
    panel.hidden = false;
    message.textContent = '';
    await load();
  });

  $('admin-signout').addEventListener('click', async () => {
    const ending = session;
    showSignIn('');
    if (ending) await api.signOut(ending);
  });

  $('admin-refresh').addEventListener('click', async () => {
    message.textContent = '';
    await load();
  });

  // --------------------------------------------------------------------- list

  async function load() {
    if (!live()) return;
    const listed = await api.listRequests(session);
    if (!listed.ok) {
      if (!lostAccess(listed.reason)) message.textContent = ACTION_FAILURES[listed.reason] ?? ACTION_FAILURES.failed;
      return;
    }
    const waiting = listed.requests.filter((r) => r.status === 'pending');
    const decided = listed.requests.filter((r) => r.status !== 'pending');
    $('admin-waiting').replaceChildren(...waiting.map(waitingCard));
    $('admin-decided').replaceChildren(...decided.map(decidedCard));
    $('admin-waiting-count').textContent = waiting.length ? `(${waiting.length})` : '';
    $('admin-waiting-empty').hidden = waiting.length > 0;
    $('admin-decided-empty').hidden = decided.length > 0;
  }

  function cardBase(request) {
    const card = el(doc, 'li', 'request-card');
    card.dataset.requestId = request.id;
    card.append(el(doc, 'h3', '', request.clinicName));
    const meta = el(doc, 'div', 'meta');
    meta.append(el(doc, 'span', 'email', request.email));
    meta.append(el(doc, 'span', 'when', `Asked on ${when(request.createdAt)}`));
    card.append(meta);
    return card;
  }

  function waitingCard(request) {
    const card = cardBase(request);
    if (request.hasAccount) card.append(el(doc, 'span', 'badge warn', 'Has an account already'));
    const actions = el(doc, 'div', 'actions');
    card.append(actions);

    const choose = () => {
      actions.replaceChildren(
        button(doc, 'button small', 'Approve', () =>
          confirmStep(`Create an account for ${request.email}?`, 'Create account', 'button small', approve)),
        button(doc, 'button quiet small', 'Decline', () =>
          confirmStep('Decline this request? No message is sent.', 'Decline', 'button danger small', decline)),
      );
    };

    /** A second tap before anything happens: both decisions are hard to take back. */
    const confirmStep = (question, label, className, action) => {
      const go = button(doc, className, label, async () => {
        for (const b of actions.querySelectorAll('button')) b.disabled = true;
        await action();
      });
      actions.replaceChildren(el(doc, 'p', 'ask', question), go, button(doc, 'button quiet small', 'Cancel', choose));
      go.focus();
    };

    const settle = async (note) => {
      message.textContent = note;
      await load();
    };

    const failed = async (reason) => {
      if (lostAccess(reason)) return;
      message.textContent = ACTION_FAILURES[reason] ?? ACTION_FAILURES.failed;
      if (reason === 'not_waiting') await load();
      else choose();
    };

    const approve = async () => {
      if (!live()) return;
      const result = await api.approveRequest(session, request.id);
      if (!result.ok) return failed(result.reason);
      message.textContent = '';
      showCredentials(request, result);
    };

    const decline = async () => {
      if (!live()) return;
      const result = await api.declineRequest(session, request.id);
      if (!result.ok) return failed(result.reason);
      await settle(result.declined ? `Declined the request from ${request.email}.` : ACTION_FAILURES.not_waiting);
    };

    choose();
    return card;
  }

  function decidedCard(request) {
    const card = cardBase(request);
    const approved = request.status === 'approved';
    const label = approved ? 'Approved' : 'Declined';
    card.append(el(doc, 'span', approved ? 'badge' : 'badge declined', `${label} on ${when(request.decidedAt)}`));
    return card;
  }

  // -------------------------------------------------------------- credentials

  const leaveWarning = (event) => event.preventDefault();

  function showCredentials(request, result) {
    $('admin-credentials-clinic').textContent = request.clinicName;
    $('admin-credentials-email').textContent = result.email;
    $('admin-credentials-password').textContent = result.temporaryPassword;
    $('admin-credentials-status').textContent = '';
    // Closing the tab now would lose the only copy of the password.
    win.addEventListener('beforeunload', leaveWarning);
    dialog.showModal();
    $('admin-credentials-copy').focus();
  }

  $('admin-credentials-copy').addEventListener('click', async () => {
    const text = `Email address: ${$('admin-credentials-email').textContent}\n` +
      `Temporary password: ${$('admin-credentials-password').textContent}`;
    try {
      await win.navigator.clipboard.writeText(text);
      $('admin-credentials-status').textContent = 'Copied.';
    } catch {
      $('admin-credentials-status').textContent = 'Copying did not work here. Select the text and copy it by hand.';
    }
  });

  // Escape must not close the only view of the password; the button does.
  dialog.addEventListener('cancel', (event) => event.preventDefault());

  dialog.addEventListener('close', async () => {
    win.removeEventListener('beforeunload', leaveWarning);
    const email = $('admin-credentials-email').textContent;
    $('admin-credentials-email').textContent = '';
    $('admin-credentials-password').textContent = '';
    $('admin-credentials-status').textContent = '';
    message.textContent = `Account created for ${email}.`;
    await load();
  });
}
