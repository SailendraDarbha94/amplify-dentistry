import { assert, assertEquals, assertFalse, assertStringIncludes } from '@std/assert';
import {
  buildMessages,
  cleanFindings,
  cleanMobile,
  type DraftRequest,
  finishDraft,
  ModelBusyError,
  type ModelReply,
  parseDraftRequest,
  writeDraft,
} from './dantai_draft.ts';
import {
  DANTAI_SYSTEM_PROMPT,
  DraftOutput,
  FINDING_KINDS,
  FINDING_SURFACES,
  HISTORY_KEYS,
  MAX_FINDINGS,
  MAX_TRANSCRIPT_LENGTH,
  NOTE_SECTION_KEYS,
  SPOKEN_KEYS,
} from './dantai_prompt.ts';

const CLINIC = 'aaaaaaaa-0000-4000-8000-000000000001';
const SESSION = 'dddddddd-0000-4000-8000-000000000001';

const body = {
  clinicId: CLINIC,
  sessionId: SESSION,
  transcript: '  pain in lower left back tooth three days, amoxicillin 500 three times a day ',
  context: {
    ageYears: 42,
    sex: 'female',
    historyOnFile: true,
    conditions: ['diabetes', 'made-up', 'allergies'],
    allergies: ['Penicillin'],
    medications: ['Metformin 500 mg'],
  },
  skippedQuestionIds: ['tooth', 'bad id!', 7],
  drugNames: ['Metronidazole', 'Amoxicillin', 'Amoxicillin', ''],
};

function request(): DraftRequest {
  const parsed = parseDraftRequest(body);
  assert(parsed.ok);
  return parsed.value;
}

/** A model answer with every field present, as the schema demands. */
function answer(overrides: Record<string, unknown> = {}): string {
  return JSON.stringify({
    note: {
      ...Object.fromEntries(NOTE_SECTION_KEYS.map((k) => [k, null])),
      chiefComplaint: 'Pain in 36 for 3 days',
      advice: '   ',
    },
    history: { answers: [], allergies: [], noKnownAllergies: false, medications: [] },
    prescription: [],
    findings: [],
    questions: [],
    spoken: { name: null, ageYears: null, sex: null, phone: null },
    nextVisit: {
      count: null,
      unit: null,
      weekday: null,
      day: null,
      month: null,
      said: '',
      reason: null,
    },
    ...overrides,
  });
}

function reply(text: string, stopReason = 'end_turn'): ModelReply {
  return {
    stopReason,
    text,
    model: 'claude-opus-5-5',
    usage: { inputTokens: 900, outputTokens: 300, cacheReadTokens: 1400, cacheWriteTokens: 0 },
  };
}

Deno.test('parseDraftRequest keeps what the server uses, within limits', () => {
  const r = request();
  assertEquals(
    r.transcript,
    'pain in lower left back tooth three days, amoxicillin 500 three times a day',
  );
  assertEquals(r.context, {
    ageYears: 42,
    sex: 'female',
    historyOnFile: true,
    conditions: ['diabetes', 'allergies'],
    allergies: ['Penicillin'],
    medications: ['Metformin 500 mg'],
  });
  assertEquals(r.skippedQuestionIds, ['tooth']);
  assertEquals(r.drugNames, ['Amoxicillin', 'Metronidazole']);
});

Deno.test('parseDraftRequest drops anything that is not asked for', () => {
  const parsed = parseDraftRequest({ ...body, patientName: 'Asha', phone: '+919111111111' });
  assert(parsed.ok);
  assertEquals(Object.keys(parsed.value).sort(), [
    'clinicId',
    'context',
    'drugNames',
    'sessionId',
    'skippedQuestionIds',
    'transcript',
  ]);
  const sent = JSON.stringify(buildMessages(parsed.value));
  assertFalse(sent.includes('Asha'));
  assertFalse(sent.includes('9111111111'));
});

Deno.test('parseDraftRequest refuses a malformed request', () => {
  const bad = (b: unknown) => {
    const parsed = parseDraftRequest(b);
    assert(!parsed.ok);
    return parsed.message;
  };
  bad(null);
  bad('text');
  assertStringIncludes(bad({ ...body, clinicId: 'clinic-1' }), 'clinicId');
  assertStringIncludes(bad({ ...body, sessionId: undefined }), 'sessionId');
  assertStringIncludes(bad({ ...body, transcript: '   ' }), 'empty');
  assertStringIncludes(
    bad({ ...body, transcript: 'x'.repeat(MAX_TRANSCRIPT_LENGTH + 1) }),
    'longer',
  );
});

Deno.test('parseDraftRequest falls back on a missing or odd context', () => {
  const parsed = parseDraftRequest({ ...body, context: { ageYears: 4.5, sex: 'robot' } });
  assert(parsed.ok);
  assertEquals(parsed.value.context, {
    ageYears: null,
    sex: 'unspecified',
    historyOnFile: false,
    conditions: [],
    allergies: [],
    medications: [],
  });
  const none = parseDraftRequest({
    ...body,
    context: undefined,
    drugNames: 'x',
    skippedQuestionIds: null,
  });
  assert(none.ok);
  assertEquals(none.value.drugNames, []);
  assertEquals(none.value.skippedQuestionIds, []);
});

Deno.test('buildMessages puts the cached parts first and the patient last', () => {
  const messages = buildMessages(request());
  assertEquals(messages.system.length, 1);
  assertEquals(messages.system[0].text, DANTAI_SYSTEM_PROMPT);
  assertEquals(messages.system[0].cache_control, { type: 'ephemeral' });
  assertEquals(messages.user.length, 2);
  assertStringIncludes(messages.user[0].text, '- Amoxicillin\n- Metronidazole');
  assertEquals(messages.user[0].cache_control, { type: 'ephemeral' });
  assertEquals(messages.user[1].cache_control, undefined);
  const last = JSON.parse(messages.user[1].text);
  assertEquals(Object.keys(last), ['context', 'skippedQuestionIds', 'transcript']);
  // The same clinic sends the same cached bytes whatever order the phone listed its drugs in.
  const shuffled = parseDraftRequest({ ...body, drugNames: ['Amoxicillin', 'Metronidazole'] });
  assert(shuffled.ok);
  assertEquals(buildMessages(shuffled.value).user[0].text, messages.user[0].text);
});

Deno.test('the system prompt names every key of the contract and carries no request data', () => {
  for (const key of [...NOTE_SECTION_KEYS, ...HISTORY_KEYS]) {
    assertStringIncludes(DANTAI_SYSTEM_PROMPT, key);
  }
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, 'chiefComplaint, allergies, pregnancy');
  assertFalse(DANTAI_SYSTEM_PROMPT.includes('undefined'));
});

Deno.test('finishDraft keeps what was said and drops blanks', () => {
  const finished = finishDraft(
    answer({
      history: {
        answers: [{ key: 'diabetes', yes: true, detail: ' HbA1c 7.2 ' }],
        allergies: [{ substance: ' Sulfa ', reaction: '' }, { substance: '  ', reaction: 'rash' }],
        noKnownAllergies: true,
        medications: [' Aspirin 75 mg ', ''],
      },
      prescription: [
        {
          drug: ' Amoxicillin ',
          strength: '500 mg',
          form: null,
          dose: '1 capsule',
          frequency: '1-1-1',
          durationDays: 5,
          instructions: ' ',
        },
        {
          drug: 'Ibuprofen',
          strength: null,
          form: null,
          dose: null,
          frequency: null,
          durationDays: 400,
          instructions: null,
        },
        {
          drug: 'Paracetamol',
          strength: null,
          form: null,
          dose: null,
          frequency: null,
          durationDays: 2.5,
          instructions: null,
        },
        {
          drug: '  ',
          strength: null,
          form: null,
          dose: null,
          frequency: null,
          durationDays: 3,
          instructions: null,
        },
      ],
    }),
    [],
  );
  assert(finished.ok);
  const { draft } = finished.value;
  assertEquals(draft.note, { chiefComplaint: 'Pain in 36 for 3 days' });
  assertEquals(draft.history.answers, [{ key: 'diabetes', yes: true, detail: 'HbA1c 7.2' }]);
  assertEquals(draft.history.allergies, [{ substance: 'Sulfa', reaction: null }]);
  // "No allergies" cannot stand beside a named allergy.
  assertEquals(draft.history.noKnownAllergies, false);
  assertEquals(draft.history.medications, ['Aspirin 75 mg']);
  assertEquals(draft.prescription.map((l) => [l.drug, l.durationDays, l.instructions]), [
    ['Amoxicillin', 5, null],
    ['Ibuprofen', null, null],
    ['Paracetamol', null, null],
  ]);
});

Deno.test('finishDraft passes on who the dentist named, outside the draft', () => {
  assertEquals(Object.keys(DraftOutput.shape.spoken.shape), [...SPOKEN_KEYS]);
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, 'Who the dentist named');

  const spoken = (fields: Record<string, unknown>) => ({
    name: null,
    ageYears: null,
    sex: null,
    phone: null,
    ...fields,
  });
  const said = finishDraft(
    answer({
      spoken: { name: '  Ramesh Kumar ', ageYears: 32, sex: 'male', phone: '98765 43210' },
    }),
    [],
  );
  assert(said.ok);
  assertEquals(said.value.spoken, {
    name: 'Ramesh Kumar',
    ageYears: 32,
    sex: 'male',
    phone: '9876543210',
  });
  // Never in the record: the draft holds the note, the history, the prescription, the findings for
  // the tooth chart and the next visit only.
  assertEquals(Object.keys(said.value.draft), [
    'note',
    'history',
    'prescription',
    'findings',
    'nextVisit',
  ]);
  const record = JSON.stringify(said.value.draft);
  assertFalse(record.includes('Ramesh'));
  assertFalse(record.includes('9876543210'));

  const nothing = finishDraft(answer(), []);
  assert(nothing.ok);
  assertEquals(nothing.value.spoken, spoken({}));

  for (
    const [given, kept] of [[32.7, 32], [0, 0], [120, 120], [121, null], [-3, null]] as const
  ) {
    const odd = finishDraft(answer({ spoken: spoken({ name: '   ', ageYears: given }) }), []);
    assert(odd.ok);
    assertEquals(odd.value.spoken, spoken({ ageYears: kept }));
  }
  const long = finishDraft(answer({ spoken: spoken({ name: 'A'.repeat(200) }) }), []);
  assert(long.ok);
  assertEquals(long.value.spoken.name?.length, 80);

  // A sex outside the three, or a model answer without the object, does not fit the schema.
  assertFalse(finishDraft(answer({ spoken: spoken({ sex: 'man' }) }), []).ok);
  const without = JSON.parse(answer());
  delete without.spoken;
  assertFalse(finishDraft(JSON.stringify(without), []).ok);
});

/** One finding as the model returns it. */
function finding(fields: Record<string, unknown>): Record<string, unknown> {
  return { tooth: '36', kind: 'caries', said: 'caries', surfaces: [], grade: null, ...fields };
}

Deno.test('finishDraft passes on the findings for the tooth chart, inside the draft', () => {
  const finished = finishDraft(
    answer({
      findings: [
        finding({ said: ' deep caries ', surfaces: ['mesial', 'occlusal', 'mesial'] }),
        finding({ tooth: '31', kind: 'mobility', said: 'grade 2 mobile', grade: 2 }),
        finding({ tooth: '11', kind: 'fracture', said: 'fractured incisal edge' }),
        finding({ tooth: '75', kind: 'missing', said: 'missing' }),
      ],
    }),
    [],
  );
  assert(finished.ok);
  assertEquals(finished.value.draft.findings, [
    {
      tooth: '36',
      kind: 'caries',
      said: 'deep caries',
      surfaces: ['mesial', 'occlusal'],
      grade: null,
    },
    { tooth: '31', kind: 'mobility', said: 'grade 2 mobile', surfaces: [], grade: 2 },
    { tooth: '11', kind: 'fracture', said: 'fractured incisal edge', surfaces: [], grade: null },
    { tooth: '75', kind: 'missing', said: 'missing', surfaces: [], grade: null },
  ]);
  // Nothing dictated for the chart is an empty list, never an absent one.
  const none = finishDraft(answer(), []);
  assert(none.ok);
  assertEquals(none.value.draft.findings, []);
});

Deno.test('cleanFindings drops a tooth that is not FDI and keeps only what the chart records', () => {
  const cleaned = cleanFindings(
    [
      // Not teeth: Universal 19, a quadrant that does not exist, a sixth primary tooth, words.
      finding({ tooth: '19' }),
      finding({ tooth: '96' }),
      finding({ tooth: '56' }),
      finding({ tooth: 'lower left first molar' }),
      finding({ tooth: '3 6' }),
      finding({ tooth: ' 46 ', said: 'x'.repeat(300) }),
      // A grade only for mobility, and only 1 to 3; surfaces only for caries and a fracture.
      finding({ tooth: '16', grade: 3 }),
      finding({ tooth: '41', kind: 'mobility', grade: 4, surfaces: ['mesial'] }),
      finding({ tooth: '42', kind: 'mobility', grade: 1.5 }),
      finding({ tooth: '48', kind: 'missing', surfaces: ['occlusal'], grade: 1 }),
    ] as Parameters<typeof cleanFindings>[0],
  );
  assertEquals(cleaned.map((f) => [f.tooth, f.kind, f.surfaces, f.grade]), [
    ['46', 'caries', [], null],
    ['16', 'caries', [], null],
    ['41', 'mobility', [], null],
    ['42', 'mobility', [], null],
    ['48', 'missing', [], null],
  ]);
  assertEquals(cleaned[0].said.length, 120);
});

Deno.test('cleanFindings keeps the later of two entries for one tooth and kind, and caps the list', () => {
  const corrected = cleanFindings(
    [
      finding({ said: 'caries' }),
      finding({ tooth: '37', said: 'caries' }),
      finding({ said: 'deep caries', surfaces: ['distal'] }),
      finding({ kind: 'fracture', said: 'fractured cusp' }),
    ] as Parameters<typeof cleanFindings>[0],
  );
  assertEquals(corrected.map((f) => [f.tooth, f.kind, f.said]), [
    ['37', 'caries', 'caries'],
    ['36', 'caries', 'deep caries'],
    ['36', 'fracture', 'fractured cusp'],
  ]);

  const teeth = [1, 2, 3, 4].flatMap((q) => [1, 2, 3, 4, 5, 6, 7, 8].map((n) => `${q}${n}`));
  const many = cleanFindings(
    teeth.flatMap((tooth) => [
      finding({ tooth }),
      finding({ tooth, kind: 'mobility', said: 'mobile' }),
    ]) as Parameters<typeof cleanFindings>[0],
  );
  assertEquals(many.length, MAX_FINDINGS);
});

Deno.test('the schema and the prompt name the same finding kinds and surfaces as the contract', () => {
  const shape = DraftOutput.shape.findings.element.shape;
  assertEquals(shape.kind.options, [...FINDING_KINDS]);
  assertEquals(shape.surfaces.element.options, [...FINDING_SURFACES]);
  assertEquals(Object.keys(shape), ['tooth', 'kind', 'said', 'surfaces', 'grade']);
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, '# The tooth chart');
  for (const kind of FINDING_KINDS) assertStringIncludes(DANTAI_SYSTEM_PROMPT, `- ${kind}:`);
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, FINDING_SURFACES.join(', '));
  // What keeps a mark on the chart the dentist's own finding.
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, 'Not a complaint or a symptom');
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, 'Not a diagnosis');
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, 'do not guess the tooth');

  // A kind or a surface outside the contract does not fit the schema, nor does an answer without
  // the list.
  assertFalse(finishDraft(answer({ findings: [finding({ kind: 'abscess' })] }), []).ok);
  assertFalse(finishDraft(answer({ findings: [finding({ surfaces: ['root'] })] }), []).ok);
  const without = JSON.parse(answer());
  delete without.findings;
  assertFalse(finishDraft(JSON.stringify(without), []).ok);
});

Deno.test('cleanMobile keeps ten digits of an Indian mobile and refuses the rest', () => {
  assertEquals(cleanMobile('9876543210'), '9876543210');
  assertEquals(cleanMobile(' 98765-43210 '), '9876543210');
  assertEquals(cleanMobile('+91 98765 43210'), '9876543210');
  assertEquals(cleanMobile('09876543210'), '9876543210');
  for (
    const odd of ['987654321', '98765432100', '1234567890', '5876543210', 'nine eight', '', null]
  ) {
    assertEquals(cleanMobile(odd), null, String(odd));
  }
});

Deno.test('finishDraft caps the questions and leaves out skipped, repeated and malformed ones', () => {
  const finished = finishDraft(
    answer({
      questions: [
        { id: 'tooth', text: 'Which tooth?' },
        { id: 'duration', text: 'Since when?' },
        { id: 'duration', text: 'For how long?' },
        { id: 'bad id!', text: 'Malformed id' },
        { id: 'empty', text: '   ' },
        { id: 'diagnosis', text: 'What is the diagnosis?' },
        { id: 'allergies', text: 'Any drug allergies?' },
        { id: 'followUp', text: 'When is the review?' },
      ],
    }),
    ['tooth'],
  );
  assert(finished.ok);
  assertEquals(finished.value.questions, [
    { id: 'duration', text: 'Since when?' },
    { id: 'diagnosis', text: 'What is the diagnosis?' },
    { id: 'allergies', text: 'Any drug allergies?' },
  ]);
});

Deno.test('finishDraft refuses what does not fit the schema', () => {
  assertFalse(finishDraft('not json', []).ok);
  assertFalse(finishDraft('{}', []).ok);
  assertFalse(finishDraft(answer({ prescription: [{ drug: 'Amoxicillin' }] }), []).ok);
  assertFalse(
    finishDraft(
      answer({
        history: {
          answers: [{ key: 'gout', yes: true, detail: null }],
          allergies: [],
          noKnownAllergies: false,
          medications: [],
        },
      }),
      [],
    ).ok,
  );
});

Deno.test('writeDraft returns the checked draft and the reply for the meter', async () => {
  const seen: unknown[] = [];
  const outcome = await writeDraft(request(), (messages) => {
    seen.push(messages);
    return Promise.resolve(reply(answer({ questions: [{ id: 'tooth', text: 'Which tooth?' }] })));
  });
  assert(outcome.ok);
  assertEquals(outcome.response.draft.note.chiefComplaint, 'Pain in 36 for 3 days');
  // The request skipped "tooth", so the model's question about it is not passed on.
  assertEquals(outcome.response.questions, []);
  assertEquals(outcome.reply.usage.inputTokens, 900);
  assertEquals(seen.length, 1);
});

Deno.test('writeDraft never passes on a refused, cut-off or malformed answer', async () => {
  const refused = await writeDraft(request(), () => Promise.resolve(reply('', 'refusal')));
  assert(!refused.ok);
  assertEquals(refused.code, 'failed');
  assert(refused.reply); // still booked: the call was made

  const cut = await writeDraft(
    request(),
    () => Promise.resolve(reply(answer().slice(0, 80), 'max_tokens')),
  );
  assert(!cut.ok && cut.code === 'failed');

  const malformed = await writeDraft(request(), () => Promise.resolve(reply('{"note": {}}')));
  assert(!malformed.ok && malformed.code === 'failed' && malformed.reply !== undefined);
});

Deno.test('writeDraft tells a busy model from a failing one', async () => {
  const busy = await writeDraft(request(), () => Promise.reject(new ModelBusyError('429')));
  assert(!busy.ok);
  assertEquals(busy.code, 'busy');
  assertEquals(busy.reply, undefined); // nothing to book

  const broken = await writeDraft(request(), () => Promise.reject(new Error('Claude API 401')));
  assert(!broken.ok);
  assertEquals(broken.code, 'failed');
});
