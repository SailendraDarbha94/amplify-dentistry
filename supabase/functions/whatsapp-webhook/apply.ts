// apply.ts
// Stores what a webhook POST reported: delivery statuses and confirmations. Says whether Meta should
// send the same POST again, which it does for days when it does not get a 200.

import type { RpcClient } from '../_shared/rpc.ts';
import { maskPhone } from '../_shared/supabase.ts';
import { isConfirmation, type ParsedWebhook } from './parse.ts';

export interface WebhookResult {
  /** True when a write failed and the POST can safely be sent again. */
  retry: boolean;
  summary: {
    statuses: number;
    applied: number;
    replies: number;
    confirmed: number;
    failed: number;
    ignoredFields: string[];
  };
}

/**
 * Applies the statuses, then the confirmations. A status can be applied twice without harm: it only
 * moves forward. A confirmation cannot: a second "1" confirms the patient's next appointment as well.
 * So once a confirmation from this POST is stored, the POST is not asked for again.
 */
export async function applyWebhook(
  parsed: ParsedWebhook,
  client: RpcClient,
): Promise<WebhookResult> {
  let applied = 0;
  let confirmed = 0;
  let failed = 0;

  for (const s of parsed.statuses) {
    const { data, error } = await client.rpc('apply_whatsapp_status', {
      p_provider_message_id: s.providerMessageId,
      p_status: s.status,
      p_timestamp: s.timestamp.toISOString(),
      p_error: s.error ?? null,
      p_payload: Object.keys(s.payload).length > 0 ? s.payload : null,
    });
    if (error) {
      failed++;
      console.error('apply_whatsapp_status failed', s.providerMessageId, error.message);
    } else if (data === true) applied++;
  }

  for (const r of parsed.replies) {
    if (!isConfirmation(r.text)) {
      console.log(`whatsapp-webhook reply from ${maskPhone(r.from)} ignored (not a confirmation)`);
      continue;
    }
    const { data, error } = await client.rpc('confirm_appointment_from_reply', {
      p_phone: r.from,
      p_text: r.text,
      p_phone_number_id: r.phoneNumberId || null,
      p_context_message_id: r.contextMessageId ?? null,
    });
    if (error) {
      failed++;
      console.error('confirm_appointment_from_reply failed', error.message);
    } else if (data) {
      confirmed++;
      console.log(`whatsapp-webhook appointment ${data} confirmed by ${maskPhone(r.from)}`);
    }
  }

  return {
    retry: failed > 0 && confirmed === 0,
    summary: {
      statuses: parsed.statuses.length,
      applied,
      replies: parsed.replies.length,
      confirmed,
      failed,
      ignoredFields: parsed.ignoredFields,
    },
  };
}
