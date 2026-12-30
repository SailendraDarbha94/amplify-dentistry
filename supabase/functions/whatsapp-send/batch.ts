// batch.ts
// Sends the claimed rows and records each outcome. A row whose outcome is not recorded comes due again
// when its 10-minute lease ends, and the patient gets the message twice; so the record is tried again,
// one row's failure never stops the others, and a few go out side by side so that a slow Meta does not
// run the function out of its time with rows still in hand.

import {
  buildTemplatePayload,
  MissingVariableError,
  sendTemplateMessage,
} from '../_shared/meta.ts';
import type { RpcClient } from '../_shared/rpc.ts';
import { maskPhone } from '../_shared/supabase.ts';
import { findTemplate } from '../_shared/templates.ts';

export interface ClaimedRow {
  id: string;
  clinic_id: string;
  patient_id: string | null;
  template_code: string;
  category: string;
  to_phone: string;
  variables: Record<string, string>;
  attempts: number;
  patient_language: string;
  phone_number_id: string;
  waba_id: string;
  access_token: string;
}

export interface Summary {
  claimed: number;
  sent: number;
  retried: number;
  failed: number;
  errors: string[];
}

export interface Outcome {
  status: 'sent' | 'retry' | 'failed';
  providerMessageId?: string;
  error?: string;
}

/** With 15 s per call to Meta, 25 rows take 75 s at the very worst. */
const SIDE_BY_SIDE = 5;
const RECORD_ATTEMPTS = 3;

export async function sendBatch(
  rows: readonly ClaimedRow[],
  client: RpcClient,
  send: (row: ClaimedRow) => Promise<Outcome> = sendOne,
  retryDelayMs = 500,
): Promise<Summary> {
  const summary: Summary = { claimed: rows.length, sent: 0, retried: 0, failed: 0, errors: [] };
  const queue = [...rows];

  async function worker(): Promise<void> {
    for (let row = queue.shift(); row; row = queue.shift()) {
      const outcome = await outcomeOf(row, send);
      const recordError = await record(client, row.id, outcome, retryDelayMs);
      if (recordError) {
        // The 10-minute lease will release the row for another attempt; say so loudly.
        console.error('record_whatsapp_result failed', row.id, recordError);
        summary.errors.push(`${row.id}: ${recordError}`);
      }
      if (outcome.status === 'sent') summary.sent++;
      else if (outcome.status === 'retry') summary.retried++;
      else summary.failed++;
      console.log(
        `whatsapp-send ${row.template_code} -> ${maskPhone(row.to_phone)} ${outcome.status}` +
          (outcome.error ? ` ${outcome.error}` : ''),
      );
    }
  }

  await Promise.all(Array.from({ length: SIDE_BY_SIDE }, worker));
  return summary;
}

/** A row that breaks the code is this row's failure, not the batch's. */
async function outcomeOf(
  row: ClaimedRow,
  send: (row: ClaimedRow) => Promise<Outcome>,
): Promise<Outcome> {
  try {
    return await send(row);
  } catch (e) {
    return { status: 'retry', error: `unexpected: ${e instanceof Error ? e.name : 'error'}` };
  }
}

/** Records [outcome], trying again when the database did not answer. Returns the last error, if any. */
async function record(
  client: RpcClient,
  id: string,
  outcome: Outcome,
  retryDelayMs: number,
): Promise<string | null> {
  let last: string | null = null;
  for (let attempt = 0; attempt < RECORD_ATTEMPTS; attempt++) {
    if (attempt > 0) await new Promise((resolve) => setTimeout(resolve, retryDelayMs * attempt));
    // Recording twice is harmless: the second call finds the row resolved. A 'retry' only moves the
    // next attempt by the moments in between.
    const { error } = await client.rpc('record_whatsapp_result', {
      p_id: id,
      p_status: outcome.status,
      p_provider_message_id: outcome.providerMessageId ?? null,
      p_error: outcome.error ?? null,
    });
    if (!error) return null;
    last = error.message;
  }
  return last;
}

async function sendOne(row: ClaimedRow): Promise<Outcome> {
  const template = findTemplate(row.template_code, row.patient_language);
  if (!template) {
    return { status: 'failed', error: `template ${row.template_code} is not in the export` };
  }
  let payload;
  try {
    payload = buildTemplatePayload({ to: row.to_phone, template, variables: row.variables ?? {} });
  } catch (e) {
    if (e instanceof MissingVariableError || e instanceof RangeError) {
      return { status: 'failed', error: e.message };
    }
    throw e;
  }
  const result = await sendTemplateMessage({
    phoneNumberId: row.phone_number_id,
    accessToken: row.access_token,
    payload,
  });
  if (result.ok) return { status: 'sent', providerMessageId: result.providerMessageId };
  return { status: result.permanent ? 'failed' : 'retry', error: result.message };
}
