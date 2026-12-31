import { assert, assertEquals, assertStringIncludes } from '@std/assert';
import { finishDraft } from './dantai_draft.ts';
import { cleanNextVisit } from './dantai_next_visit.ts';
import {
  DANTAI_SYSTEM_PROMPT,
  DraftOutput,
  NEXT_VISIT_UNITS,
  NEXT_VISIT_WEEKDAYS,
  NOTE_SECTION_KEYS,
} from './dantai_prompt.ts';
import contract from './dantai_contract.json' with { type: 'json' };

function said(fields: Record<string, unknown> = {}) {
  return {
    count: null,
    unit: null,
    weekday: null,
    day: null,
    month: null,
    said: 'review after one week',
    reason: null,
    ...fields,
  };
}

function answer(nextVisit: unknown): string {
  return JSON.stringify({
    note: {
      ...Object.fromEntries(NOTE_SECTION_KEYS.map((k) => [k, null])),
      followUp: 'Review after 1 week for suture removal',
    },
    history: { answers: [], allergies: [], noKnownAllergies: false, medications: [] },
    prescription: [],
    findings: [],
    questions: [],
    spoken: { name: null, ageYears: null, sex: null, phone: null },
    nextVisit,
  });
}

Deno.test('finishDraft passes on the next visit as said, inside the draft, and works no date out', () => {
  const finished = finishDraft(
    answer(said({ count: 1, unit: 'weeks', reason: '  suture removal ' })),
    [],
  );
  assert(finished.ok);
  assertEquals(finished.value.draft.nextVisit, {
    count: 1,
    unit: 'weeks',
    weekday: null,
    day: null,
    month: null,
    said: 'review after one week',
    reason: 'suture removal',
  });
  // The note keeps its own follow-up line.
  assertEquals(finished.value.draft.note.followUp, 'Review after 1 week for suture removal');

  // Nothing said about when: every field null, and the phone gets none.
  const none = finishDraft(answer(said({ said: '' })), []);
  assert(none.ok);
  assertEquals(none.value.draft.nextVisit, null);
});

Deno.test('cleanNextVisit keeps one form: a date, else a day of the week, else an interval', () => {
  const date = cleanNextVisit(
    said({ day: 15, month: 1, weekday: 'monday', count: 2, unit: 'weeks' }),
  );
  assertEquals([date?.day, date?.month, date?.weekday, date?.count, date?.unit], [
    15,
    1,
    null,
    null,
    null,
  ]);
  const dayOnly = cleanNextVisit(said({ day: 15 }));
  assertEquals([dayOnly?.day, dayOnly?.month], [15, null]);

  const weekday = cleanNextVisit(said({ weekday: 'friday', count: 3, unit: 'days' }));
  assertEquals([weekday?.weekday, weekday?.count, weekday?.unit], ['friday', null, null]);

  const interval = cleanNextVisit(said({ count: 6, unit: 'months' }));
  assertEquals([interval?.count, interval?.unit], [6, 'months']);
});

Deno.test('cleanNextVisit drops what cannot be a visit to book', () => {
  for (
    const bad of [
      said(), // nothing said about when
      said({ count: 0, unit: 'days' }),
      said({ count: 1.5, unit: 'weeks' }),
      said({ count: 3, unit: null }),
      said({ count: 3, unit: 'years' }),
      said({ count: 731, unit: 'days' }),
      said({ count: 105, unit: 'weeks' }),
      said({ count: 25, unit: 'months' }),
      said({ day: 0 }),
      said({ day: 32 }),
      said({ day: 15, month: 13 }), // not "the 15th of this month"
      said({ day: 15.5 }),
      said({ weekday: 'someday' }),
    ]
  ) {
    assertEquals(cleanNextVisit(bad), null, JSON.stringify(bad));
  }
  // A date that is no date is not rescued by an interval beside it.
  assertEquals(cleanNextVisit(said({ day: 15, month: 13, count: 1, unit: 'weeks' })), null);
});

Deno.test('cleanNextVisit trims the words and caps their length', () => {
  const visit = cleanNextVisit(
    said({ count: 1, unit: 'days', said: `  ${'a'.repeat(200)} `, reason: 'r'.repeat(200) }),
  );
  assertEquals(visit?.said.length, 120);
  assertEquals(visit?.reason?.length, 80);
  assertEquals(cleanNextVisit(said({ count: 1, unit: 'days', reason: '   ' }))?.reason, null);
});

Deno.test('the schema and the prompt name the same units and weekdays as the contract', () => {
  assertEquals(NEXT_VISIT_UNITS, contract.nextVisitUnits);
  assertEquals(NEXT_VISIT_WEEKDAYS, contract.nextVisitWeekdays);
  const ok = DraftOutput.safeParse(JSON.parse(answer(said({ count: 1, unit: 'weeks' }))));
  assert(ok.success);
  assert(!DraftOutput.safeParse(JSON.parse(answer(said({ count: 1, unit: 'years' })))).success);
  assert(!DraftOutput.safeParse(JSON.parse(answer(said({ weekday: 'someday' })))).success);
  // Always there, as `spoken` is: a missing next visit is a malformed answer.
  assert(!DraftOutput.safeParse(JSON.parse(answer(null))).success);
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, '# The next visit');
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, 'It books nothing itself.');
  assertStringIncludes(DANTAI_SYSTEM_PROMPT, 'days, weeks, months');
});
