// whatsapp-send
// Drains the WhatsApp send queue: claims a batch through app.claim_whatsapp_batch (rows move to
// 'sending' atomically, so two overlapping invocations never send the same message), posts each as a
// Meta template message, and records the outcome through app.record_whatsapp_result.
// Invoked every minute by pg_cron via pg_net (0009) and callable by hand with the service-role key:
//   curl -X POST "$SUPABASE_URL/functions/v1/whatsapp-send" -H "Authorization: Bearer $SERVICE_ROLE_KEY"
// Environment: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (platform), optional WHATSAPP_SEND_BEARER,
// optional WHATSAPP_BATCH_SIZE (default 25).

import { isServiceRequest, json, serviceClient } from '../_shared/supabase.ts';
import { type ClaimedRow, sendBatch } from './batch.ts';

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'POST only' }, 405);
  if (!isServiceRequest(req)) return json({ error: 'unauthorised' }, 401);

  const supabase = serviceClient();
  const limit = Number(Deno.env.get('WHATSAPP_BATCH_SIZE') ?? 25);
  const { data, error } = await supabase.rpc('claim_whatsapp_batch', { p_limit: limit });
  if (error) {
    console.error('claim_whatsapp_batch failed', error.message);
    return json({ error: error.message }, 500);
  }
  return json(await sendBatch((data ?? []) as ClaimedRow[], supabase));
});
