# ampdent_dantai

dantAI: the dentist dictates a visit, the app shows a draft of the case file and the questions still
open, and nothing is saved until the dentist approves it. This package is the part that needs no
network and no Flutter. The app (`apps/app_mobile/lib/features/dantai/`) supplies the microphone, the
screens and the backend client; two Supabase Edge Functions (`supabase/functions/dantai-transcribe`,
`dantai-draft`) hold the keys of the speech service (Sarvam) and the language model (Claude).

```
lib/src/case_draft.dart                  CaseDraft: note sections, HistoryPatch, DictatedRxLine, DraftQuestion
lib/src/dictated_finding.dart            DictatedFinding: a finding said for one tooth, for the tooth chart
lib/src/dantai_backend.dart              DantaiBackend interface, SpeechClip, DraftRequest, PatientContext, DantaiException
lib/src/speech/utterance_segmenter.dart  cuts 16 kHz PCM into clips at pauses (30 s is the speech service's limit)
lib/src/speech/wav.dart                  PCM -> WAV
lib/src/question_rules.dart              the questions the app itself insists on, and the merge with the server's
lib/src/drug_matcher.dart                a dictated drug -> the clinic's drug list, or nothing
lib/src/next_visit.dart                  DictatedNextVisit: when the dentist said to come back, and the day that is
lib/src/dantai_status.dart               the add-on switch and the month's usage, as the server reports them
```

## Rules this package encodes

- **dantAI writes down what the dentist said.** It never proposes a diagnosis, a treatment or a drug.
  The server prompt says so (`supabase/functions/_shared/dantai_prompt.ts`); this package never fills a
  clinical value either: a dictated line carries only what was dictated.
- **A draft is not a record.** The clinical tables are append-only, so nothing reaches them before
  the dentist approves the review page. Until then the app keeps the `CaseDraft` in a file of its own
  on the phone, so that a closed app loses nothing (apps/app_mobile, `DictationStore`); it is never
  synced and never sent to the server, and it goes on approval, on discard or after seven days.
- **Questions are shown, not spoken.** The app's own (`requiredQuestions`: chief complaint, allergies
  and pregnancy before any drug, the missing parts of a dictated drug) are worked out on the phone and
  do not depend on the model. At most four are shown; a skipped one is not asked again.
- **A wrong drug is worse than no drug.** `matchDictatedDrug` returns nothing when no entry or more
  than one fits, and flags a dictated strength the drug list does not have. The app carries a line into
  a prescription only when the match is clean and no recorded allergy matches; everything else the
  dentist adds on the prescription page.
- **No patient identity leaves the phone in a request.** `PatientContext` is age, sex and what the
  history on file says. What the dentist says aloud is sent as said.
- **A dictation can land in the wrong file.** The server returns the name and age it heard beside the
  draft (`SpokenIdentity`); `patientMismatch` compares them on the phone with the open file. Names
  agree when they share a part and neither contradicts the other, with the usual spellings of one
  name folded together (`namesAgree`, `foldName`); the age may be a year off. A difference is a
  warning the dentist confirms or backs out of before approval, never a block: recognition mishears
  names. Neither value is written to the record or to the audit entry.
- **The app offers files, it never picks one.** For a dictation started without a patient,
  `matchPatients` lists the patients a spoken name can mean: those whose name agrees, the fuller
  agreement first, and only when none agrees the look-alikes a misheard name produces (a letter away,
  or sharing a part). The dentist taps one or searches; the request for such a dictation carries an
  empty `PatientContext`.
- **dantAI never books an appointment.** When the dentist says when the patient should come back, the
  server returns it as it was said (`DictatedNextVisit`: an interval, a day of the week or a date, with
  the words and the reason said), never a date it worked out; a range, a condition or more than one
  visit comes back as nothing and stays in the note. `dateAfter` works the day out on the phone: a
  month is a calendar month, a day of the week is the next one and never today, a date is its next
  occurrence, and nothing further than two years on. The app shows the day on the review page and,
  after approval, opens its booking form with it; the dentist books there.
- **dantAI never creates a patient.** For someone with no file, the app opens the patient form filled
  in from `SpokenIdentity` (`splitName` for the name; age, sex and mobile number when said). The
  dentist checks it, adds what the form demands (a guardian for anyone under 18) and saves; only then
  does the dictation move to the new file. The server refuses a dictated number that is not a ten-digit
  Indian mobile, and so does `SpokenIdentity.fromJson`.
- **The tooth chart gets only what was said for a tooth.** `DictatedFinding` is a finding the dentist
  stated for one tooth they named: caries, a fracture, mobility or a missing tooth, the four the chart
  draws a mark for. `fromJson` refuses a tooth that is not a two-digit FDI number and any other kind, keeps
  surfaces only for caries and a fracture and a grade only for mobility, and nothing is added that was
  not said: no surface, no grade, no ICDAS code ("deep" stays the dentist's word). A complaint ("pain
  in 36"), a diagnosis and treatment stay in the note. The app checks each finding against the chart
  and writes only the rows the dentist leaves ticked (`ChartProposal` in the app).

## The contract with the server

`supabase/functions/_shared/dantai_contract.json` lists the note section keys, the history keys, the
frequency notation, the reserved question ids, the keys of `spoken`, the finding kinds and surface names, and the limits. The Dart constants are the source;
`test/case_draft_test.dart` fails when the JSON differs, and the functions read the JSON.
`test/next_visit_test.dart` does the same for the units and days of the week of a next visit.

## The segmenter

`UtteranceSegmenter` ends a clip at a 0.9 s pause, at a short gap once the clip is 18 s long, or at
25 s. It measures the room's noise (the quietest slice of the last 3 s) so steady noise such as suction
is not taken for speech, and reports a timeout after 5 s of silence so listening stops by itself.

Its thresholds were set on synthetic signals (`test/utterance_segmenter_test.dart`). They have not
been tried on recordings from a working surgery: speech quieter than twice the room's noise is treated
as silence and lost. Tune `SegmenterConfig` on real dictations before relying on it.

## Tests

```bash
cd packages/dantai && flutter test
```
