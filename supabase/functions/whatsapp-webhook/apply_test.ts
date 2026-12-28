import { assertEquals } from '@std/assert';
import type { RpcClient } from '../_shared/rpc.ts';
import { applyWebhook } from './apply.ts';
import type { ParsedWebhook } from './parse.ts';

const at = new Date('2026-12-29T04:30:00Z');
const status = (id: string) => ({
  providerMessageId: id,
  status: 'delivered' as const,
  timestamp: at,
  payload: {},
});
const reply = (from: string, text = '1') => ({
  from,
  text,
  phoneNumberId: 'p',
  inboundMessageId: `in.${from}`,
  timestamp: at,
});
const webhook = (parts: Partial<ParsedWebhook>): ParsedWebhook => ({
  statuses: [],
  replies: [],
  ignoredFields: [],
  ...parts,
});

/** Answers with an error for the message ids and numbers in [refuses]. */
function database(refuses: string[] = []): RpcClient {
  return {
    rpc: (fn, args) => {
      const key = String(args.p_provider_message_id ?? args.p_phone);
      if (refuses.includes(key)) {
        return Promise.resolve({ data: null, error: { message: 'connection lost' } });
      }
      return Promise.resolve({
        data: fn === 'apply_whatsapp_status' ? true : 'appointment',
        error: null,
      });
    },
  };
}

Deno.test('a POST that is stored whole is not asked for again', async () => {
  const result = await applyWebhook(
    webhook({ statuses: [status('a')], replies: [reply('91')] }),
    database(),
  );
  assertEquals(result.retry, false);
  assertEquals([result.summary.applied, result.summary.confirmed, result.summary.failed], [
    1,
    1,
    0,
  ]);
});

Deno.test('a status the database refused is asked for again, and the rest is still stored', async () => {
  const result = await applyWebhook(
    webhook({ statuses: [status('a'), status('b')] }),
    database(['a']),
  );
  assertEquals(result.retry, true);
  assertEquals(result.summary.applied, 1);
});

Deno.test('a confirmation the database refused is asked for again', async () => {
  assertEquals(
    (await applyWebhook(webhook({ replies: [reply('91')] }), database(['91']))).retry,
    true,
  );
});

Deno.test('nothing is asked for again once a confirmation is stored: it would confirm the next visit', async () => {
  const result = await applyWebhook(
    webhook({ statuses: [status('a')], replies: [reply('91')] }),
    database(['a']),
  );
  assertEquals(result.retry, false);
});

Deno.test('a reply that confirms nothing, and a message we never sent, are fine', async () => {
  const client: RpcClient = { rpc: () => Promise.resolve({ data: false, error: null }) };
  const result = await applyWebhook(
    webhook({ statuses: [status('other')], replies: [reply('91', 'thank you')] }),
    client,
  );
  assertEquals([result.retry, result.summary.applied, result.summary.confirmed], [false, 0, 0]);
});
