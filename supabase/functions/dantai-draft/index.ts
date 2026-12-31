// dantai-draft
// Everything dictated so far in, a draft of the case file and the open questions out. The phone
// posts JSON with the caller's Supabase JWT:
//   { clinicId, sessionId, transcript, context: { ageYears, sex, historyOnFile, conditions,
//     allergies, medications }, skippedQuestionIds, drugNames }
// (no patient name, phone number or address is ever part of it) and gets
//   { draft: { note, history, prescription, findings }, questions: [{ id, text }], spoken }
// (findings: what the dentist stated for a tooth, for the tooth chart; the phone checks each against
// the chart and saves none before the dentist approves)
// The function keeps no conversation: each request carries the whole transcript. It checks the caller
// through app.dantai_gate, asks Claude for the draft under a JSON schema, checks the answer against
// that schema again, books the tokens to the meter and returns. The model only structures what the
// dentist said; the prompt in _shared/dantai_prompt.ts says why and how.
// draft.nextVisit is when the dentist said the patient should come back, as it was said (an interval, a
// day of the week or a date; null when none was said): the function works out no date, and the phone
// only opens its booking form with the day.
// Errors are { error: not_enabled | not_allowed | rejected | busy | failed }.
// Nothing is stored. Logs carry ids, token counts and error codes, never the transcript or the draft.
// Environment: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (platform), ANTHROPIC_API_KEY,
// optional DANTAI_MODEL (claude-opus-5-5), DANTAI_EFFORT (low), DANTAI_FALLBACKS (on; "off" disables
// the server-side fallback, a beta feature that re-runs a declined request on another model).

import Anthropic from '@anthropic-ai/sdk';
import { zodOutputFormat } from '@anthropic-ai/sdk/helpers/zod';
import {
  bookUsage,
  dantaiError,
  passGate,
  serviceClient,
  userClient,
} from '../_shared/dantai_auth.ts';
import {
  ModelBusyError,
  type ModelMessages,
  type ModelReply,
  parseDraftRequest,
  writeDraft,
} from '../_shared/dantai_draft.ts';
import { DraftOutput } from '../_shared/dantai_prompt.ts';
import { json, requireEnv } from '../_shared/supabase.ts';

type Effort = 'low' | 'medium' | 'high' | 'xhigh' | 'max';
const EFFORTS: readonly Effort[] = ['low', 'medium', 'high', 'xhigh', 'max'];

function effortFromEnv(): Effort {
  const value = Deno.env.get('DANTAI_EFFORT');
  return EFFORTS.find((e) => e === value) ?? 'low';
}

/** Calls Claude. Rate limits, overload and network errors become ModelBusyError (worth a retry). */
async function callClaude(messages: ModelMessages): Promise<ModelReply> {
  const client = new Anthropic({
    apiKey: requireEnv('ANTHROPIC_API_KEY'),
    maxRetries: 1,
    timeout: 60_000,
  });
  const fallbacks = (Deno.env.get('DANTAI_FALLBACKS') ?? 'on') !== 'off';
  // The helper turns the zod schema into the JSON schema the API accepts; the answer is checked
  // against the zod schema again in finishDraft.
  const { type, schema } = zodOutputFormat(DraftOutput);
  const params = {
    model: Deno.env.get('DANTAI_MODEL') ?? 'claude-opus-5-5',
    max_tokens: 16000,
    output_config: { effort: effortFromEnv(), format: { type, schema } },
    system: messages.system,
    messages: [{ role: 'user' as const, content: messages.user }],
  };
  try {
    const response = fallbacks
      ? await client.beta.messages.create({
        ...params,
        betas: ['server-side-fallback-2026-07-01'],
        fallbacks: 'default',
      })
      : await client.messages.create(params);
    let text = '';
    for (const block of response.content) {
      if (block.type === 'text') text += block.text;
    }
    return {
      stopReason: response.stop_reason,
      text,
      model: response.model,
      usage: {
        inputTokens: response.usage.input_tokens,
        outputTokens: response.usage.output_tokens,
        cacheReadTokens: response.usage.cache_read_input_tokens ?? 0,
        cacheWriteTokens: response.usage.cache_creation_input_tokens ?? 0,
      },
    };
  } catch (error) {
    if (
      error instanceof Anthropic.RateLimitError ||
      error instanceof Anthropic.InternalServerError ||
      error instanceof Anthropic.APIConnectionError
    ) {
      throw new ModelBusyError(error.message);
    }
    if (error instanceof Anthropic.APIError) {
      throw new Error(`Claude API ${error.status}: ${error.message}`);
    }
    throw error;
  }
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return dantaiError('rejected', 405, 'POST only');
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return dantaiError('rejected', 400, 'body must be JSON');
  }
  const parsed = parseDraftRequest(body);
  if (!parsed.ok) return dantaiError('rejected', 400, parsed.message);
  const request = parsed.value;

  const gated = await passGate(userClient(req), request.clinicId);
  if (!gated.ok) return gated.response;

  const outcome = await writeDraft(request, callClaude);
  // A call that reached the model is booked whether or not its answer was usable: it was paid for.
  if (outcome.reply) {
    await bookUsage(serviceClient(), {
      gate: gated.gate,
      sessionId: request.sessionId,
      kind: 'draft',
      inputTokens: outcome.reply.usage.inputTokens,
      outputTokens: outcome.reply.usage.outputTokens,
      cacheReadTokens: outcome.reply.usage.cacheReadTokens,
      cacheWriteTokens: outcome.reply.usage.cacheWriteTokens,
      model: outcome.reply.model,
    });
  }
  if (!outcome.ok) {
    console.error(`dantai-draft ${outcome.code} session=${request.sessionId}: ${outcome.message}`);
    return outcome.code === 'busy' ? dantaiError('busy', 503) : dantaiError('failed', 502);
  }
  const usage = outcome.reply.usage;
  console.log(
    `dantai-draft ok session=${request.sessionId} model=${outcome.reply.model} in=${usage.inputTokens} ` +
      `out=${usage.outputTokens} cacheRead=${usage.cacheReadTokens} cacheWrite=${usage.cacheWriteTokens}`,
  );
  return json(outcome.response);
});
