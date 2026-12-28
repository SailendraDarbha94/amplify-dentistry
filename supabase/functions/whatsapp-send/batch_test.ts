import { assert, assertEquals } from '@std/assert';
import type { RpcClient } from '../_shared/rpc.ts';
import { type ClaimedRow, type Outcome, sendBatch } from './batch.ts';

const row = (id: string): ClaimedRow => ({
  id,
  clinic_id: 'c',
  patient_id: null,
  template_code: 'APPT_REMINDER',
  category: 'utility',
  to_phone: '+919876543210',
  variables: {},
  attempts: 1,
  patient_language: 'en',
  phone_number_id: 'p',
  waba_id: 'w',
  access_token: 't',
});

/** Records what is stored; the first [failures] calls answer with an error. */
class FakeDatabase implements RpcClient {
  readonly stored = new Map<string, unknown>();
  calls = 0;
  constructor(private failures = 0) {}
  rpc(_: string, args: Record<string, unknown>) {
    this.calls++;
    if (this.failures-- > 0) {
      return Promise.resolve({ data: null, error: { message: 'connection lost' } });
    }
    this.stored.set(args.p_id as string, args.p_status);
    return Promise.resolve({ data: true, error: null });
  }
}

const sent = (r: ClaimedRow): Promise<Outcome> =>
  Promise.resolve({ status: 'sent', providerMessageId: `wamid.${r.id}` });

Deno.test('a sent message whose record failed once is recorded, not left to be sent again', async () => {
  const db = new FakeDatabase(2);
  const summary = await sendBatch([row('a')], db, sent, 0);
  assertEquals(db.stored.get('a'), 'sent');
  assertEquals(summary, { claimed: 1, sent: 1, retried: 0, failed: 0, errors: [] });
});

Deno.test('a record that keeps failing is reported and given up', async () => {
  const db = new FakeDatabase(99);
  const summary = await sendBatch([row('a')], db, sent, 0);
  assertEquals(db.calls, 3);
  assertEquals(summary.errors, ['a: connection lost']);
});

Deno.test('one row that breaks does not stop the others', async () => {
  const db = new FakeDatabase();
  const rows = ['a', 'bad', 'b', 'c', 'd', 'e', 'f'].map(row);
  const summary = await sendBatch(rows, db, (r) => {
    if (r.id === 'bad') throw new TypeError('+919876543210 is odd');
    return sent(r);
  }, 0);
  assertEquals(summary, { claimed: 7, sent: 6, retried: 1, failed: 0, errors: [] });
  assertEquals(db.stored.get('bad'), 'retry');
  assertEquals(db.stored.size, 7);
});

Deno.test('a slow Meta holds up a fifth of the batch, never all of it, and no row goes twice', async () => {
  const db = new FakeDatabase();
  let open = 0;
  let most = 0;
  const seen: string[] = [];
  await sendBatch(Array.from({ length: 25 }, (_, i) => row(`${i}`)), db, async (r) => {
    seen.push(r.id);
    most = Math.max(most, ++open);
    await new Promise((resolve) => setTimeout(resolve, 2));
    open--;
    return { status: 'retry', error: 'network: slow' };
  }, 0);
  assertEquals(most, 5);
  assertEquals(new Set(seen).size, 25);
  assertEquals(seen.length, 25);
  assert([...db.stored.values()].every((s) => s === 'retry'));
});
