import { assert, assertEquals } from '@std/assert';
import { bookUsage, type Gate, isUuid, passGate, type RpcClient } from './dantai_auth.ts';

const CLINIC = 'aaaaaaaa-0000-4000-8000-000000000001';
const MEMBER = 'aaaaaaaa-0000-4000-8000-00000000000a';
const USER = '11111111-1111-4111-8111-111111111111';
const SESSION = 'dddddddd-0000-4000-8000-000000000001';

function client(
  result: { data: unknown; error: { code?: string; message: string } | null },
  calls: { fn: string; args: Record<string, unknown> }[] = [],
): RpcClient {
  return {
    rpc(fn, args) {
      calls.push({ fn, args });
      return Promise.resolve(result);
    },
  };
}

async function errorOf(response: Response): Promise<[number, string]> {
  return [response.status, (await response.json()).error];
}

Deno.test('isUuid', () => {
  assert(isUuid(CLINIC));
  assert(!isUuid('clinic-1'));
  assert(!isUuid(null));
  assert(!isUuid(`${CLINIC} or 1=1`));
});

Deno.test('passGate returns the member the database names', async () => {
  const calls: { fn: string; args: Record<string, unknown> }[] = [];
  const result = await passGate(
    client({ data: { memberId: MEMBER, userId: USER, role: 'ownerDentist' }, error: null }, calls),
    CLINIC,
  );
  assert(result.ok);
  assertEquals(result.gate, {
    clinicId: CLINIC,
    memberId: MEMBER,
    userId: USER,
    role: 'ownerDentist',
  });
  assertEquals(calls, [{ fn: 'dantai_gate', args: { p_clinic: CLINIC } }]);
});

Deno.test('passGate maps the database refusals', async () => {
  const off = await passGate(
    client({ data: null, error: { code: 'DA001', message: 'off' } }),
    CLINIC,
  );
  assert(!off.ok);
  assertEquals(await errorOf(off.response), [403, 'not_enabled']);

  const stranger = await passGate(
    client({ data: null, error: { code: '42501', message: 'not a member' } }),
    CLINIC,
  );
  assert(!stranger.ok);
  assertEquals(await errorOf(stranger.response), [403, 'not_allowed']);

  const broken = await passGate(client({ data: null, error: { message: 'timeout' } }), CLINIC);
  assert(!broken.ok);
  assertEquals(await errorOf(broken.response), [500, 'failed']);

  const empty = await passGate(client({ data: {}, error: null }), CLINIC);
  assert(!empty.ok);
  assertEquals(await errorOf(empty.response), [500, 'failed']);
});

Deno.test('passGate refuses a malformed clinic id without asking the database', async () => {
  const calls: { fn: string; args: Record<string, unknown> }[] = [];
  const result = await passGate(client({ data: null, error: null }, calls), 'not-a-uuid');
  assert(!result.ok);
  assertEquals(await errorOf(result.response), [400, 'rejected']);
  assertEquals(calls.length, 0);
});

const gate: Gate = { clinicId: CLINIC, memberId: MEMBER, userId: USER, role: 'ownerDentist' };

Deno.test('bookUsage books a clip and a draft', async () => {
  const calls: { fn: string; args: Record<string, unknown> }[] = [];
  const ok = client({ data: 'id', error: null }, calls);
  assert(await bookUsage(ok, { gate, sessionId: SESSION, kind: 'speech', audioMs: 12400.4 }));
  assert(
    await bookUsage(ok, {
      gate,
      sessionId: SESSION,
      kind: 'draft',
      inputTokens: 900,
      outputTokens: 400,
      cacheReadTokens: 1300,
      cacheWriteTokens: 0,
      model: 'claude-opus-5-5',
    }),
  );
  assertEquals(calls[0], {
    fn: 'record_dantai_usage',
    args: {
      p_clinic: CLINIC,
      p_member: MEMBER,
      p_user: USER,
      p_session: SESSION,
      p_kind: 'speech',
      p_audio_ms: 12400,
      p_input_tokens: 0,
      p_output_tokens: 0,
      p_cache_read_tokens: 0,
      p_cache_write_tokens: 0,
      p_model: null,
    },
  });
  assertEquals(calls[1].args.p_kind, 'draft');
  assertEquals(calls[1].args.p_input_tokens, 900);
  assertEquals(calls[1].args.p_cache_read_tokens, 1300);
  assertEquals(calls[1].args.p_model, 'claude-opus-5-5');
});

Deno.test('bookUsage reports a failure without throwing', async () => {
  const failing = client({ data: null, error: { message: 'connection lost' } });
  assertEquals(
    await bookUsage(failing, { gate, sessionId: SESSION, kind: 'speech', audioMs: 1000 }),
    false,
  );
});
