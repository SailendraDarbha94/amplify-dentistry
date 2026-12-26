-- 0017_keep_estimate_plan_snapshot.sql
-- estimates.plan_snapshot (0016) is the plan the patient was given; once stored it must not be lost.
--   A phone that pulled an estimate on a build without the column, and then updated, holds that estimate
--   with a null there. A push sends the whole row, so when that phone issues the next version and marks this
--   one superseded, it would erase the plan here and, with the next pull, on every other phone. The trigger
--   keeps the stored plan when an update carries none. Nothing clears the column on purpose: an estimate's
--   plan is frozen at issue.
--
-- Apply this together with 0016, before a phone runs a build that writes the column.

create or replace function app.estimates_keep_plan_snapshot()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.plan_snapshot := coalesce(new.plan_snapshot, old.plan_snapshot);
  return new;
end
$$;
revoke all on function app.estimates_keep_plan_snapshot() from public, anon, authenticated;

create trigger estimates_keep_plan_snapshot
  before update on public.estimates
  for each row execute function app.estimates_keep_plan_snapshot();
