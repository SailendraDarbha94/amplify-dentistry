-- 0018_accepted_estimate.sql
-- Schema parity with Drift schema v9 (the Dart side is the contract):
--   treatment_plans.accepted_estimate_id: the estimate the patient signed when they accepted the plan, so only
--   that version prints the signer, whichever phone issued the others and whatever their clocks say. Null on a
--   plan not accepted, accepted without a written estimate, or accepted by a build without the column (the
--   phone then works it out: acceptedEstimateOf in ampdent_core). No foreign key: plans are pushed before the
--   estimates that belong to them.
--
--   As with estimates.plan_snapshot (0017), a phone that pulled the plan on a build without the column, and
--   then updated, holds a null there and would erase the value with its next push of the plan. The trigger
--   keeps it for as long as the acceptance it was recorded for stands. When the plan is accepted again on
--   other lines, the stored estimate belongs to another signature: it goes, also when an older build, which
--   does not send the column, made the change. Two phones that accept the same lines on the same estimate
--   keep it.
--
-- Apply this before a phone runs a build that writes the column: a server without it refuses that phone's
-- plans. Older builds ignore the column on pull and do not send it.

alter table public.treatment_plans
  add column accepted_estimate_id uuid;
comment on column public.treatment_plans.accepted_estimate_id is
  'Estimate the patient signed at acceptance (estimates.id, no foreign key); null when none or not recorded.';

create or replace function app.treatment_plans_keep_accepted_estimate()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.accepted_at is not distinct from old.accepted_at then
    new.accepted_estimate_id := coalesce(new.accepted_estimate_id, old.accepted_estimate_id);
  elsif new.accepted_estimate_id = old.accepted_estimate_id
        and (new.accepted_at is null or new.snapshot_hash is distinct from old.snapshot_hash) then
    new.accepted_estimate_id := null;
  end if;
  return new;
end
$$;
revoke all on function app.treatment_plans_keep_accepted_estimate() from public, anon, authenticated;

create trigger treatment_plans_keep_accepted_estimate
  before update on public.treatment_plans
  for each row execute function app.treatment_plans_keep_accepted_estimate();
