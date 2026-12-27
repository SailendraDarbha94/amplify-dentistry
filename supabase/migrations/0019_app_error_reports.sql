-- 0019_app_error_reports.sql
-- Error reports from the phones. The app turns an error into a report made of names from its own code
-- (the error's class, the frames of its stack trace, a logger tag, a result code), counts and times; it
-- never sends an exception message, a log line or anything else written at run time, because those can
-- quote what was on the screen (apps/app_mobile/lib/core/error_reports/error_scrub.dart). The database
-- holds the same line: every text column has a shape it must match, and a stack keeps only lines that
-- are stack frames.
--   1. public.app_error_reports: one row per report. Nobody reads or writes it through the API; rows
--      arrive through report_app_errors and are read by the service role (the vendor, in the
--      dashboard). It holds no clinic and no patient, only the account that sent it.
--   2. app.report_app_errors(p_reports): any signed-in account sends a batch. A report whose id is
--      already stored is skipped, so a batch sent twice is stored once; a report that is not in shape is
--      skipped rather than refused, so one bad report cannot block a phone's queue; an account stores at
--      most app.error_report_daily_limit() reports a day.
--   3. public.app_error_summary: the same error in the same place as one line, newest first, with how
--      often, on which versions and at which clinics. Service role only.

-- ---------------------------------------------------------------------------
-- 1. Reports
-- ---------------------------------------------------------------------------

create table public.app_error_reports (
  id             uuid primary key,
  user_id        uuid references auth.users (id) on delete set null,
  kind           text not null check (kind in ('flutter', 'uncaught', 'logged')),
  -- A class name as Dart prints it, `_Map<String, int>`: a space only after a comma, so not a phrase.
  error_type     text not null check (error_type ~ '^[A-Za-z_$]([A-Za-z0-9_$<>.?]|, ){0,79}$'),
  code           text check (code ~ '^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}( [A-Za-z0-9][A-Za-z0-9_.-]{0,39})?$'),
  library        text check (library ~ '^[A-Za-z][A-Za-z ]{0,39}$'),
  tag            text check (tag ~ '^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}$'),
  stack          text not null default '' check (length(stack) <= 6000),
  fingerprint    text not null check (fingerprint ~ '^[0-9a-f]{16}$'),
  occurrences    integer not null default 1 check (occurrences >= 1),
  first_seen_at  timestamptz not null,
  last_seen_at   timestamptz not null,
  app_version    text not null check (app_version ~ '^[0-9A-Za-z][0-9A-Za-z.+-]{0,31}$'),
  platform       text not null check (platform in ('android', 'ios', 'other')),
  os_version     text not null default '' check (os_version ~ '^[A-Za-z0-9 ._:+#()/,?-]{0,120}$'),
  received_at    timestamptz not null default now()
);

comment on table public.app_error_reports is
  'Error reports sent by the app through report_app_errors: error class, stack frames, counts, build. No message text, no clinic, no patient. Read by the service role only.';

create index app_error_reports_received_idx on public.app_error_reports (received_at);
create index app_error_reports_fingerprint_idx on public.app_error_reports (fingerprint, last_seen_at);
create index app_error_reports_user_received_idx on public.app_error_reports (user_id, received_at);

-- No policy: with row level security on, the API roles see and write nothing here.
alter table public.app_error_reports enable row level security;
revoke all on table public.app_error_reports from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Sending a batch
-- ---------------------------------------------------------------------------

-- Reports one account may store in 24 hours. A phone keeps at most 30 waiting and makes at most 60 a
-- launch, so a working app is far below it.
create or replace function app.error_report_daily_limit()
returns integer language sql immutable set search_path = '' as
$$ select 200; $$;

-- The lines of p_stack that are stack frames as the app writes them, `function (package:x/y.dart:1:2)`,
-- or the marker of an asynchronous gap. Anything else is dropped.
create or replace function app.error_report_frames(p_stack text)
returns text
language sql
immutable
set search_path = ''
as $$
  select left(coalesce(string_agg(t.line, E'\n' order by t.n), ''), 6000)
  from regexp_split_to_table(coalesce(p_stack, ''), E'\n') with ordinality as t(line, n)
  where t.n <= 80
    and (t.line = '<asynchronous suspension>'
      or t.line ~ '^[]A-Za-z0-9_$#<>.,=+*/%~&|^! [-]{1,200} \((package|dart|file|org-dartlang-[a-z-]+):[^[:space:]()]{1,255}\)$');
$$;

create or replace function app.report_app_errors(p_reports jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user    uuid := (select auth.uid());
  v_room    integer;
  v_stored  integer := 0;
  v_rows    integer;
  r         jsonb;
begin
  if v_user is null then
    raise exception 'sign in to send error reports' using errcode = 'insufficient_privilege';
  end if;
  if p_reports is null or jsonb_typeof(p_reports) <> 'array' then
    return 0;
  end if;
  select app.error_report_daily_limit() - count(*) into v_room
  from public.app_error_reports as e
  where e.user_id = v_user and e.received_at > now() - interval '1 day';

  for r in select t.value from jsonb_array_elements(p_reports) with ordinality as t(value, n) where t.n <= 50
  loop
    exit when v_room <= 0;
    begin
      insert into public.app_error_reports (
        id, user_id, kind, error_type, code, library, tag, stack, fingerprint, occurrences,
        first_seen_at, last_seen_at, app_version, platform, os_version)
      values (
        (r ->> 'id')::uuid, v_user, r ->> 'kind', r ->> 'errorType', r ->> 'code', r ->> 'library',
        r ->> 'tag', app.error_report_frames(r ->> 'stack'), r ->> 'fingerprint',
        greatest(coalesce((r ->> 'count')::integer, 1), 1),
        least((r ->> 'firstAt')::timestamptz, now()),
        least(coalesce((r ->> 'lastAt')::timestamptz, (r ->> 'firstAt')::timestamptz), now()),
        r ->> 'appVersion', r ->> 'platform', coalesce(r ->> 'osVersion', ''))
      on conflict (id) do nothing;
      get diagnostics v_rows = row_count;
      v_room := v_room - v_rows;
      v_stored := v_stored + v_rows;
    exception when data_exception or integrity_constraint_violation then
      -- Not a report in shape (a text column that is not a name, a date that is not one): skipped.
      null;
    end;
  end loop;
  return v_stored;
end
$$;

revoke all on function app.error_report_daily_limit() from public, anon;
revoke all on function app.error_report_frames(text) from public, anon;
revoke all on function app.report_app_errors(jsonb) from public, anon;
grant execute on function app.error_report_daily_limit() to authenticated, service_role;
grant execute on function app.error_report_frames(text) to authenticated, service_role;
grant execute on function app.report_app_errors(jsonb) to authenticated, service_role;

-- Public wrapper (PostgREST exposes the public schema only).
create or replace function public.report_app_errors(p_reports jsonb)
returns integer language sql set search_path = '' as
$$ select app.report_app_errors(p_reports); $$;

revoke all on function public.report_app_errors(jsonb) from public, anon;
grant execute on function public.report_app_errors(jsonb) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Reading them
-- ---------------------------------------------------------------------------

-- security_invoker: the view reads the table as whoever queries it, so the table's row level security
-- holds here too.
create view public.app_error_summary
with (security_invoker = true)
as
select e.fingerprint,
       e.kind,
       e.error_type,
       max(e.code)                                        as code,
       max(e.tag)                                         as tag,
       split_part(min(e.stack), E'\n', 1)                 as top_frame,
       sum(e.occurrences)                                 as occurrences,
       count(*)                                           as reports,
       count(distinct e.user_id)                          as accounts,
       min(e.first_seen_at)                               as first_seen_at,
       max(e.last_seen_at)                                as last_seen_at,
       string_agg(distinct e.app_version, ', ')           as app_versions,
       string_agg(distinct e.platform, ', ')              as platforms,
       (select string_agg(distinct c.name, ', ')
          from public.clinic_members as m
          join public.clinics as c on c.id = m.clinic_id
         where m.user_id in (select x.user_id
                               from public.app_error_reports as x
                              where x.fingerprint = e.fingerprint)) as clinics
from public.app_error_reports as e
group by e.fingerprint, e.kind, e.error_type
order by max(e.last_seen_at) desc;

comment on view public.app_error_summary is
  'app_error_reports grouped by fingerprint (the same error in the same place), newest first. Service role only.';

revoke all on table public.app_error_summary from anon, authenticated;
grant select on table public.app_error_summary to service_role;
