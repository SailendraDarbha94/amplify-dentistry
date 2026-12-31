// dantai_draft.ts
// Transcript in, draft out. This file holds everything about a draft request that needs no network:
// checking the request, building the messages, and checking and tidying what the model returned.
// dantai-draft/index.ts supplies the model call, so these functions run in tests without a key.

import { isUuid } from './dantai_auth.ts';
import { cleanNextVisit, type NextVisit } from './dantai_next_visit.ts';
import {
  DANTAI_SYSTEM_PROMPT,
  DraftOutput,
  type DraftOutputT,
  HISTORY_KEYS,
  MAX_FINDINGS,
  MAX_MODEL_QUESTIONS,
  MAX_TRANSCRIPT_LENGTH,
  NOTE_SECTION_KEYS,
} from './dantai_prompt.ts';

/** What the phone tells the server about the patient. No identity: see PatientContext in Dart. */
export interface PatientContext {
  ageYears: number | null;
  sex: 'male' | 'female' | 'other' | 'unspecified';
  historyOnFile: boolean;
  conditions: string[];
  allergies: string[];
  medications: string[];
}

export interface DraftRequest {
  clinicId: string;
  sessionId: string;
  transcript: string;
  context: PatientContext;
  skippedQuestionIds: string[];
  drugNames: string[];
}

export type Parsed<T> = { ok: true; value: T } | { ok: false; message: string };

const SEXES = ['male', 'female', 'other', 'unspecified'] as const;
const QUESTION_ID = /^[A-Za-z0-9][A-Za-z0-9:._ +-]{0,63}$/;

function strings(value: unknown, maxItems: number, maxLength: number): string[] {
  if (!Array.isArray(value)) return [];
  const out: string[] = [];
  for (const item of value) {
    if (typeof item !== 'string') continue;
    const trimmed = item.trim();
    if (!trimmed || trimmed.length > maxLength) continue;
    out.push(trimmed);
    if (out.length === maxItems) break;
  }
  return out;
}

/** Checks a request body and keeps only the fields the server uses, within their limits. */
export function parseDraftRequest(body: unknown): Parsed<DraftRequest> {
  if (!body || typeof body !== 'object') {
    return { ok: false, message: 'body must be a JSON object' };
  }
  const b = body as Record<string, unknown>;
  if (!isUuid(b.clinicId)) return { ok: false, message: 'clinicId must be a uuid' };
  if (!isUuid(b.sessionId)) return { ok: false, message: 'sessionId must be a uuid' };
  const transcript = typeof b.transcript === 'string' ? b.transcript.trim() : '';
  if (!transcript) return { ok: false, message: 'transcript is empty' };
  if (transcript.length > MAX_TRANSCRIPT_LENGTH) {
    return { ok: false, message: `transcript is longer than ${MAX_TRANSCRIPT_LENGTH} characters` };
  }
  const c = (b.context && typeof b.context === 'object' ? b.context : {}) as Record<
    string,
    unknown
  >;
  const age = c.ageYears;
  const sex = SEXES.find((s) => s === c.sex) ?? 'unspecified';
  return {
    ok: true,
    value: {
      clinicId: b.clinicId,
      sessionId: b.sessionId,
      transcript,
      context: {
        ageYears: typeof age === 'number' && Number.isInteger(age) && age >= 0 && age <= 130
          ? age
          : null,
        sex,
        historyOnFile: c.historyOnFile === true,
        conditions: strings(c.conditions, 20, 40).filter((k) =>
          HISTORY_KEYS.includes(k) || k === 'allergies'
        ),
        allergies: strings(c.allergies, 30, 80),
        medications: strings(c.medications, 30, 80),
      },
      skippedQuestionIds: strings(b.skippedQuestionIds, 30, 64).filter((id) =>
        QUESTION_ID.test(id)
      ),
      // Sorted so the same clinic sends the same bytes every time (the block is cached).
      drugNames: [...new Set(strings(b.drugNames, 300, 80))].sort((x, y) => x.localeCompare(y)),
    },
  };
}

/** One text block of a model request; the SDK's block type is assignable from it. */
export interface TextBlock {
  type: 'text';
  text: string;
  cache_control?: { type: 'ephemeral' };
}

export interface ModelMessages {
  system: TextBlock[];
  user: TextBlock[];
}

/**
 * The messages for a request. The system prompt is identical for every request and the drug list
 * for every request of a clinic, so both end on a cache breakpoint; the patient's context and the
 * transcript come last and are never cached.
 */
export function buildMessages(request: DraftRequest): ModelMessages {
  const drugList = request.drugNames.length > 0
    ? request.drugNames.map((name) => `- ${name}`).join('\n')
    : '(no drug list was sent)';
  return {
    system: [{ type: 'text', text: DANTAI_SYSTEM_PROMPT, cache_control: { type: 'ephemeral' } }],
    user: [
      {
        type: 'text',
        text: `The clinic's drug list (generic names):\n${drugList}`,
        cache_control: { type: 'ephemeral' },
      },
      {
        type: 'text',
        text: JSON.stringify({
          context: request.context,
          skippedQuestionIds: request.skippedQuestionIds,
          transcript: request.transcript,
        }),
      },
    ],
  };
}

/** A finding the dentist stated for one tooth (`DictatedFinding` in Dart). */
export interface DraftFinding {
  /** FDI, two digits. */
  tooth: string;
  kind: string;
  /** The dentist's words for it. */
  said: string;
  surfaces: string[];
  /** Mobility grade as said, 1 to 3. */
  grade: number | null;
}

/** What the phone gets back (`DraftResult.fromJson` in Dart). */
export interface DraftResponse {
  draft: {
    note: Record<string, string>;
    history: DraftOutputT['history'];
    prescription: DraftOutputT['prescription'];
    /** For the tooth chart; an app from before it ignores the list. */
    findings: DraftFinding[];
    /** When the dentist said to come back; an app from before the booking offer ignores it. */
    nextVisit: NextVisit | null;
  };
  questions: { id: string; text: string }[];
  /**
   * Who the dentist named, as dictated: for the wrong-file check on the phone and for the form of a
   * patient who has no file yet. Never part of the draft.
   */
  spoken: {
    name: string | null;
    ageYears: number | null;
    sex: 'male' | 'female' | 'other' | null;
    phone: string | null;
  };
}

const MAX_DURATION_DAYS = 90;
const MAX_QUESTION_LENGTH = 160;
const MAX_SPOKEN_NAME_LENGTH = 80;
const MAX_SPOKEN_AGE = 120;
const INDIAN_MOBILE = /^[6-9][0-9]{9}$/;
const MAX_SAID_LENGTH = 120;
/** FDI (ISO 3950): permanent 11 to 48, primary 51 to 85. */
const FDI_TOOTH = /^(?:[1-4][1-8]|[5-8][1-5])$/;
const SURFACED_KINDS = ['caries', 'fracture'];

/**
 * The findings for the tooth chart, tidied: one whose tooth is not an FDI number is dropped (a wrong
 * tooth on the chart is worse than none), surfaces stay only where the chart records them, a
 * mobility grade only as 1 to 3, and of two entries for the same tooth and kind the later one stands.
 */
export function cleanFindings(raw: DraftOutputT['findings']): DraftFinding[] {
  const byKey = new Map<string, DraftFinding>();
  for (const f of raw) {
    const tooth = f.tooth.trim();
    if (!FDI_TOOTH.test(tooth)) continue;
    const grade = f.grade;
    const key = `${tooth}|${f.kind}`;
    // A correction replaces the earlier entry and takes its place at the end.
    byKey.delete(key);
    byKey.set(key, {
      tooth,
      kind: f.kind,
      said: f.said.trim().slice(0, MAX_SAID_LENGTH),
      surfaces: SURFACED_KINDS.includes(f.kind) ? [...new Set(f.surfaces)] : [],
      grade: f.kind === 'mobility' && grade !== null && Number.isInteger(grade) && grade >= 1 &&
          grade <= 3
        ? grade
        : null,
    });
  }
  return [...byKey.values()].slice(0, MAX_FINDINGS);
}

/**
 * A dictated mobile number as its ten digits, or null when it is not one: the country code and a
 * leading zero are dropped, anything else that is not ten digits starting 6 to 9 is refused.
 */
export function cleanMobile(value: string | null): string | null {
  let digits = (value ?? '').replace(/\D/g, '');
  if (digits.length === 12 && digits.startsWith('91')) digits = digits.slice(2);
  if (digits.length === 11 && digits.startsWith('0')) digits = digits.slice(1);
  return INDIAN_MOBILE.test(digits) ? digits : null;
}

function clean(value: string | null): string | null {
  const trimmed = (value ?? '').trim();
  return trimmed ? trimmed : null;
}

/**
 * Checks the model's JSON against the schema and tidies it: blank text becomes absent, a course that
 * is not a whole number of days from 1 to 90 loses its number (the app then asks for it), a finding
 * without an FDI tooth is dropped (cleanFindings), the questions are cut to the cap, without skipped
 * or malformed ones, and an age no patient has or a number that is not a mobile number is dropped.
 */
export function finishDraft(
  raw: string,
  skippedQuestionIds: readonly string[],
): Parsed<DraftResponse> {
  let json: unknown;
  try {
    json = JSON.parse(raw);
  } catch {
    return { ok: false, message: 'the model did not return JSON' };
  }
  const parsed = DraftOutput.safeParse(json);
  if (!parsed.success) return { ok: false, message: 'the model returned an unexpected shape' };
  const out = parsed.data;

  const note: Record<string, string> = {};
  for (const key of NOTE_SECTION_KEYS) {
    const value = clean((out.note as Record<string, string | null>)[key] ?? null);
    if (value) note[key] = value;
  }

  const allergies = out.history.allergies
    .map((a) => ({ substance: a.substance.trim(), reaction: clean(a.reaction) }))
    .filter((a) => a.substance);
  const history = {
    answers: out.history.answers.map((a) => ({ key: a.key, yes: a.yes, detail: clean(a.detail) })),
    allergies,
    noKnownAllergies: out.history.noKnownAllergies && allergies.length === 0,
    medications: out.history.medications.map((m) => m.trim()).filter(Boolean),
  };

  const prescription = out.prescription
    .map((line) => ({
      drug: line.drug.trim(),
      strength: clean(line.strength),
      form: clean(line.form),
      dose: clean(line.dose),
      frequency: clean(line.frequency),
      durationDays: line.durationDays !== null && Number.isInteger(line.durationDays) &&
          line.durationDays >= 1 && line.durationDays <= MAX_DURATION_DAYS
        ? line.durationDays
        : null,
      instructions: clean(line.instructions),
    }))
    .filter((line) => line.drug);

  const skipped = new Set(skippedQuestionIds);
  const seen = new Set<string>();
  const questions: { id: string; text: string }[] = [];
  for (const q of out.questions) {
    const id = q.id.trim();
    const text = q.text.trim().slice(0, MAX_QUESTION_LENGTH);
    if (!QUESTION_ID.test(id) || !text || skipped.has(id) || seen.has(id)) continue;
    seen.add(id);
    questions.push({ id, text });
    if (questions.length === MAX_MODEL_QUESTIONS) break;
  }

  const age = out.spoken.ageYears;
  const spoken = {
    name: clean(out.spoken.name)?.slice(0, MAX_SPOKEN_NAME_LENGTH) ?? null,
    ageYears: age !== null && Number.isFinite(age) && age >= 0 && age <= MAX_SPOKEN_AGE
      ? Math.floor(age)
      : null,
    sex: out.spoken.sex,
    phone: cleanMobile(out.spoken.phone),
  };

  const findings = cleanFindings(out.findings);
  const nextVisit = cleanNextVisit(out.nextVisit);

  return {
    ok: true,
    value: {
      draft: { note, history, prescription, findings, nextVisit },
      questions,
      spoken,
    },
  };
}

/** The parts of a model response the function reads. */
export interface ModelReply {
  stopReason: string | null;
  /** The text of the answer (the JSON). */
  text: string;
  model: string;
  usage: {
    inputTokens: number;
    outputTokens: number;
    cacheReadTokens: number;
    cacheWriteTokens: number;
  };
}

export type DraftOutcome =
  | { ok: true; response: DraftResponse; reply: ModelReply }
  | { ok: false; code: 'busy' | 'failed'; message: string; reply?: ModelReply };

/** Raised by a model call that is worth trying again later (rate limit, overload, network). */
export class ModelBusyError extends Error {}

/**
 * Asks the model for a draft through [callModel] and turns its reply into the response for the
 * phone. A refusal, a cut-off answer or a malformed one is a failure, never a partial draft: the
 * dentist is shown nothing that was not checked against the schema.
 */
export async function writeDraft(
  request: DraftRequest,
  callModel: (messages: ModelMessages) => Promise<ModelReply>,
): Promise<DraftOutcome> {
  let reply: ModelReply;
  try {
    reply = await callModel(buildMessages(request));
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    return { ok: false, code: e instanceof ModelBusyError ? 'busy' : 'failed', message };
  }
  if (reply.stopReason === 'refusal') {
    return { ok: false, code: 'failed', message: 'the model declined the request', reply };
  }
  if (reply.stopReason === 'max_tokens') {
    return { ok: false, code: 'failed', message: 'the answer was cut off', reply };
  }
  const finished = finishDraft(reply.text, request.skippedQuestionIds);
  if (!finished.ok) return { ok: false, code: 'failed', message: finished.message, reply };
  return { ok: true, response: finished.value, reply };
}
