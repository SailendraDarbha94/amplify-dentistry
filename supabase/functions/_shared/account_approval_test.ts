import { assert, assertEquals, assertMatch, assertNotEquals } from '@std/assert';
import {
  type AccountMaker,
  type ApprovalDeps,
  approveAccountRequest,
  CORS_HEADERS,
  type CreateResult,
  isAccountExistsError,
  temporaryPassword,
} from './account_approval.ts';
import type { RpcClient } from './dantai_auth.ts';

const REQUEST = '7d6f1c2e-3b4a-4c5d-8e9f-0a1b2c3d4e5f';
const ADMIN = '11111111-1111-4111-8111-111111111111';
const USER = '99999999-9999-4999-8999-999999999999';
const PASSWORD = 'Test-Only-Pass-Word';

type RpcAnswer = { data: unknown; error: { code?: string; message: string } | null };

/** A client that records its calls and answers from a table. */
function rpcStub(answers: Record<string, RpcAnswer>) {
  const calls: { fn: string; args: Record<string, unknown> }[] = [];
  const client: RpcClient = {
    rpc(fn, args) {
      calls.push({ fn, args });
      return Promise.resolve(
        answers[fn] ?? { data: null, error: { message: `no stub for ${fn}` } },
      );
    },
  };
  return { client, calls };
}

function accountsStub(result: CreateResult, removeOk = true) {
  const created: { email: string; password: string }[] = [];
  const removed: string[] = [];
  const accounts: AccountMaker = {
    create(email, password) {
      created.push({ email, password });
      return Promise.resolve(result);
    },
    remove(userId) {
      removed.push(userId);
      return Promise.resolve(removeOk);
    },
  };
  return { accounts, created, removed };
}

const WAITING: RpcAnswer = {
  data: { email: 'dentist@example.com', clinicName: 'Lakeside Dental Care', adminId: ADMIN },
  error: null,
};

function deps(
  caller: RpcClient,
  service: RpcClient,
  accounts: AccountMaker,
): ApprovalDeps {
  return { caller, service, accounts, password: () => PASSWORD };
}

/** Everything console.log and console.error wrote while `run` ran. */
async function captureLogs(run: () => Promise<void>): Promise<string> {
  const lines: string[] = [];
  const log = console.log;
  const error = console.error;
  console.log = (...args: unknown[]) => lines.push(args.join(' '));
  console.error = (...args: unknown[]) => lines.push(args.join(' '));
  try {
    await run();
  } finally {
    console.log = log;
    console.error = error;
  }
  return lines.join('\n');
}

Deno.test('an approval creates the account, books it and answers with the password once', async () => {
  const caller = rpcStub({ account_request_to_approve: WAITING });
  const service = rpcStub({ record_account_approval: { data: true, error: null } });
  const made = accountsStub({ ok: true, userId: USER });

  let res!: Response;
  const logs = await captureLogs(async () => {
    res = await approveAccountRequest(deps(caller.client, service.client, made.accounts), REQUEST);
  });

  assertEquals(res.status, 200);
  assertEquals(await res.json(), { email: 'dentist@example.com', temporaryPassword: PASSWORD });
  assertEquals(res.headers.get('cache-control'), 'no-store');
  assertEquals(res.headers.get('access-control-allow-origin'), '*');

  // The caller's own client asked the database; the service client only booked.
  assertEquals(caller.calls, [{ fn: 'account_request_to_approve', args: { p_request: REQUEST } }]);
  assertEquals(made.created, [{ email: 'dentist@example.com', password: PASSWORD }]);
  assertEquals(service.calls, [{
    fn: 'record_account_approval',
    args: { p_request: REQUEST, p_user: USER, p_admin: ADMIN },
  }]);
  assertEquals(made.removed, []);

  // Ids in the log, never the password or the address.
  assert(logs.includes(REQUEST) && logs.includes(USER));
  assert(!logs.includes(PASSWORD), 'the password must not be logged');
  assert(!logs.includes('dentist@example.com'), 'the address must not be logged');
});

Deno.test('nothing is created for a caller the database does not let through', async () => {
  const cases: [RpcAnswer, number, string][] = [
    [{ data: null, error: { code: '42501', message: 'not an admin' } }, 403, 'not_allowed'],
    [{ data: null, error: { code: 'AR002', message: 'not waiting' } }, 409, 'not_waiting'],
    [{ data: null, error: { code: 'PGRST301', message: 'JWT expired' } }, 401, 'not_signed_in'],
    [{ data: null, error: { code: 'PGRST303', message: 'JWT expired' } }, 401, 'not_signed_in'],
    [{ data: null, error: { code: '57014', message: 'cancelled' } }, 500, 'failed'],
    [{ data: null, error: { message: 'no code at all' } }, 500, 'failed'],
    // An answer without a request in it is not trusted either.
    [{ data: null, error: null }, 500, 'failed'],
    [{ data: { email: '', adminId: ADMIN }, error: null }, 500, 'failed'],
    [{ data: { email: 'dentist@example.com', adminId: 'me' }, error: null }, 500, 'failed'],
  ];
  for (const [answer, status, code] of cases) {
    const caller = rpcStub({ account_request_to_approve: answer });
    const service = rpcStub({});
    const made = accountsStub({ ok: true, userId: USER });
    let res!: Response;
    await captureLogs(async () => {
      res = await approveAccountRequest(
        deps(caller.client, service.client, made.accounts),
        REQUEST,
      );
    });
    assertEquals(res.status, status);
    assertEquals(await res.json(), { error: code });
    assertEquals(made.created, [], `no account for ${code}`);
    assertEquals(service.calls, [], `no booking for ${code}`);
  }
});

Deno.test('a request id that is not a uuid never reaches the database', async () => {
  for (const id of [undefined, null, '', 'abc', 42, { id: REQUEST }, `${REQUEST}; drop table x`]) {
    const caller = rpcStub({ account_request_to_approve: WAITING });
    const service = rpcStub({});
    const made = accountsStub({ ok: true, userId: USER });
    const res = await approveAccountRequest(deps(caller.client, service.client, made.accounts), id);
    assertEquals(res.status, 400);
    assertEquals(await res.json(), { error: 'rejected' });
    assertEquals(caller.calls, []);
    assertEquals(made.created, []);
  }
});

Deno.test('an address that already has an account is left as it is', async () => {
  const caller = rpcStub({ account_request_to_approve: WAITING });
  const service = rpcStub({});
  const made = accountsStub({ ok: false, reason: 'exists' });
  const res = await approveAccountRequest(
    deps(caller.client, service.client, made.accounts),
    REQUEST,
  );
  assertEquals(res.status, 409);
  assertEquals(await res.json(), { error: 'account_exists' });
  // The request stays waiting: nothing was booked, nothing removed.
  assertEquals(service.calls, []);
  assertEquals(made.removed, []);
});

Deno.test('when the sign-in service fails, the request stays waiting', async () => {
  const caller = rpcStub({ account_request_to_approve: WAITING });
  const service = rpcStub({});
  const made = accountsStub({ ok: false, reason: 'failed' });
  const res = await approveAccountRequest(
    deps(caller.client, service.client, made.accounts),
    REQUEST,
  );
  assertEquals(res.status, 502);
  assertEquals(await res.json(), { error: 'failed' });
  assertEquals(service.calls, []);
});

Deno.test('an account made for a request decided in between is removed again', async () => {
  const cases: [RpcAnswer, number, string][] = [
    // Someone declined or approved it while the account was being made.
    [{ data: false, error: null }, 409, 'not_waiting'],
    // The booking itself failed.
    [{ data: null, error: { code: '22023', message: 'needs an admin' } }, 500, 'failed'],
  ];
  for (const [answer, status, code] of cases) {
    const caller = rpcStub({ account_request_to_approve: WAITING });
    const service = rpcStub({ record_account_approval: answer });
    const made = accountsStub({ ok: true, userId: USER });
    let res!: Response;
    const logs = await captureLogs(async () => {
      res = await approveAccountRequest(
        deps(caller.client, service.client, made.accounts),
        REQUEST,
      );
    });
    assertEquals(res.status, status);
    const body = await res.json();
    assertEquals(body, { error: code });
    assertEquals(made.removed, [USER]);
    assert(
      !JSON.stringify(body).includes(PASSWORD),
      'no password for an approval that did not happen',
    );
    assert(!logs.includes(PASSWORD));
  }
});

Deno.test('an account that could not be removed is named in the log by its id', async () => {
  const caller = rpcStub({ account_request_to_approve: WAITING });
  const service = rpcStub({ record_account_approval: { data: false, error: null } });
  const made = accountsStub({ ok: true, userId: USER }, false);
  const logs = await captureLogs(async () => {
    await approveAccountRequest(deps(caller.client, service.client, made.accounts), REQUEST);
  });
  assert(logs.includes(USER) && logs.includes('"removed":false'));
  assert(!logs.includes(PASSWORD));
});

Deno.test('a temporary password has four groups and all three kinds of character', () => {
  const seen = new Set<string>();
  for (let i = 0; i < 200; i++) {
    const password = temporaryPassword();
    assertMatch(password, /^[a-hjkmnp-zA-HJKMNP-Z2-9]{4}(-[a-hjkmnp-zA-HJKMNP-Z2-9]{4}){3}$/);
    assertMatch(password, /[a-z]/);
    assertMatch(password, /[A-Z]/);
    assertMatch(password, /[2-9]/);
    seen.add(password);
  }
  assertEquals(seen.size, 200, 'two of 200 passwords were the same');
});

Deno.test('a temporary password takes every letter equally and retries a draw with no digit', () => {
  // Bytes 216 to 255 would favour the first letters of a 54-letter alphabet: they are skipped.
  const high = temporaryPassword((n) => {
    const bytes = new Uint8Array(n);
    for (let i = 0; i < n; i++) bytes[i] = i % 2 === 0 ? 255 : (i * 7) % 216;
    return bytes;
  });
  assertMatch(high, /^[a-hjkmnp-zA-HJKMNP-Z2-9]{4}(-[a-hjkmnp-zA-HJKMNP-Z2-9]{4}){3}$/);

  // A first draw of small letters only is thrown away; the second is used.
  let draws = 0;
  const second = temporaryPassword((n) => {
    draws++;
    const bytes = new Uint8Array(n);
    for (let i = 0; i < n; i++) bytes[i] = draws === 1 ? 0 : [0, 23, 46][i % 3];
    return bytes;
  });
  assertEquals(draws, 2);
  assertEquals(second, 'aA2a-A2aA-2aA2-aA2a');
  assertNotEquals(second, 'aaaa-aaaa-aaaa-aaaa');
});

Deno.test('the sign-in service says "exists" in several ways', () => {
  assert(isAccountExistsError({ code: 'email_exists', status: 422 }));
  assert(isAccountExistsError({ code: 'user_already_exists', status: 422 }));
  assert(
    isAccountExistsError({
      status: 422,
      message: 'A user with this email address has already been registered',
    }),
  );
  assert(
    !isAccountExistsError({ code: 'weak_password', status: 422, message: 'Password is weak' }),
  );
  assert(!isAccountExistsError({ status: 500, message: 'already registered' }));
  assert(!isAccountExistsError({}));
});

Deno.test('the preflight headers let the panel send its token and JSON', () => {
  const allowed = CORS_HEADERS['Access-Control-Allow-Headers'].split(', ');
  for (const header of ['authorization', 'apikey', 'content-type']) {
    assert(allowed.includes(header));
  }
  assert(CORS_HEADERS['Access-Control-Allow-Methods'].includes('POST'));
});
