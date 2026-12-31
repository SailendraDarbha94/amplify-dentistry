// dantai_next_visit.ts
// The next visit as the dentist said it, tidied before it goes to the phone. The server works no
// date out: the phone does, from its own date, and only opens the booking form with it.

import { NEXT_VISIT_UNITS, NEXT_VISIT_WEEKDAYS } from './dantai_prompt.ts';
import type { DraftOutputT } from './dantai_prompt.ts';

/** When the dentist said the patient should come back (`DictatedNextVisit` in Dart). */
export interface NextVisit {
  /** An interval: `count` of `unit`. */
  count: number | null;
  unit: string | null;
  /** A day of the week. */
  weekday: string | null;
  /** A date: the day of the month, and the month (1 to 12) when it was said. */
  day: number | null;
  month: number | null;
  /** The dentist's words for when. */
  said: string;
  /** What the visit is for, when it was said. */
  reason: string | null;
}

const MAX_SAID_LENGTH = 120;
const MAX_REASON_LENGTH = 80;
/** The longest interval kept, by unit: two years. */
const MAX_COUNT: Record<string, number> = { days: 730, weeks: 104, months: 24 };

function whole(value: number | null, min: number, max: number): number | null {
  return value !== null && Number.isInteger(value) && value >= min && value <= max ? value : null;
}

/**
 * The next visit in exactly one form, or null when none was said: a date (day, with the month when
 * said), else a day of the week, else an interval of at most two years. Anything else is dropped,
 * because a booking form opened on a wrong date is worse than none: the words are in the note either
 * way.
 */
export function cleanNextVisit(raw: DraftOutputT['nextVisit']): NextVisit | null {
  const said = raw.said.trim().slice(0, MAX_SAID_LENGTH);
  const reason = (raw.reason ?? '').trim().slice(0, MAX_REASON_LENGTH) || null;
  const none = { count: null, unit: null, weekday: null, day: null, month: null };

  const day = whole(raw.day, 1, 31);
  if (day !== null) {
    // A month that is not a month makes the whole date unsafe, not a date in "this month".
    if (raw.month !== null && whole(raw.month, 1, 12) === null) return null;
    return { ...none, day, month: raw.month, said, reason };
  }
  if (raw.weekday !== null && NEXT_VISIT_WEEKDAYS.includes(raw.weekday)) {
    return { ...none, weekday: raw.weekday, said, reason };
  }
  if (raw.unit !== null && NEXT_VISIT_UNITS.includes(raw.unit)) {
    const count = whole(raw.count, 1, MAX_COUNT[raw.unit] ?? 0);
    if (count !== null) return { ...none, count, unit: raw.unit, said, reason };
  }
  return null;
}
