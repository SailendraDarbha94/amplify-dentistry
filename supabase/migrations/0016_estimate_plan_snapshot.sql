-- 0016_estimate_plan_snapshot.sql
-- Schema parity with Drift schema v7 (the Dart side is the contract):
--   estimates.plan_snapshot: the plan as it was when the estimate was issued (EstimatePlanSnapshot: plan
--   title, phases, every plan line with alternatives, and whether the clinic had a GSTIN). An estimate is
--   the document the patient was given, so a reprint draws its phases and alternatives from this and never
--   from the plan, which goes on changing. Null on estimates issued before this column existed; those
--   print their own priced lines (`lines`) without phases once their plan has changed.
--
-- Apply this before a phone runs a build that writes the column: such a build pushes plan_snapshot with
-- every estimate, and a server without the column refuses the upsert. An older build ignores the column
-- on pull and leaves it untouched on push.

alter table public.estimates
  add column plan_snapshot jsonb
  check (plan_snapshot is null or jsonb_typeof(plan_snapshot) = 'object');
comment on column public.estimates.plan_snapshot is
  'EstimatePlanSnapshot JSON frozen at issue: plan title, phases, plan lines (alternatives included), clinicGstRegistered.';
