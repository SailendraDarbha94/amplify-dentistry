-- 0015_dantai.sql
-- dantAI (dictation to a draft case file) is a paid add-on charged by use. The phone never holds the
-- keys of the speech and language services: two Edge Functions (dantai-transcribe, dantai-draft) do,
-- and they need three things from the database:
--   1. public.clinic_addons: which add-ons are switched on for a clinic. Members read their clinic's
--      rows; only the service role writes them (the vendor switches an add-on on, there is no
--      self-service purchase yet).
--   2. public.dantai_usage: the meter. One row per billable call (a speech clip sent for recognition,
--      a draft written), with the member who made it. Only the service role inserts; the owner reads
--      the clinic's rows and every other member their own. No transcript, draft or audio is stored
--      here or anywhere else on the server.
--   3. app.dantai_gate(p_clinic): called by the functions under the caller's own JWT before any paid
--      work. It answers "is this account a clinician of this clinic, and is the add-on on?" in one
--      round trip and returns the member the usage is booked to.
-- app.record_dantai_usage books a call (service role only); app.get_dantai_status gives the app the
-- switch and this month's use, by member, for the settings page.

-- ---------------------------------------------------------------------------
-- 1. Add-ons
-- ---------------------------------------------------------------------------

create table public.clinic_addons (
  clinic_id   uuid not null references public.clinics (id),
  addon       text not null check (addon in ('dantai')),
  is_enabled  boolean not null default true,
  enabled_at  timestamptz not null default now(),
  note        text,
  updated_at  timestamptz not null default now(),
  primary key (clinic_id, addon)
);

comment on table public.clinic_addons is
  'Paid add-ons switched on for a clinic. Written by the service role only; members read their clinic''s rows.';

-- Like every table with updated_at: the server owns the column, and (clinic_id, updated_at) is indexed.
create index clinic_addons_clinic_updated_idx on public.clinic_addons (clinic_id, updated_at);
create trigger clinic_addons_touch_updated_at
  before insert or update on public.clinic_addons
  for each row execute function app.touch_updated_at();

alter table public.clinic_addons enable row level security;
revoke all on table public.clinic_addons from anon;

create policy clinic_addons_select_member on public.clinic_addons
  for select to authenticated
  using (clinic_id in (select app.current_clinic_ids()));

-- ---------------------------------------------------------------------------
-- 2. Usage meter
-- ---------------------------------------------------------------------------

create table public.dantai_usage (
  id                  uuid primary key default gen_random_uuid(),
  clinic_id           uuid not null references public.clinics (id),
  member_id           uuid not null references public.clinic_members (id),
  user_id             uuid references auth.users (id) on delete set null,
  session_id          uuid not null,
  kind                text not null check (kind in ('speech', 'draft')),
  audio_ms            integer not null default 0 check (audio_ms >= 0),
  input_tokens        integer not null default 0 check (input_tokens >= 0),
  output_tokens       integer not null default 0 check (output_tokens >= 0),
  cache_read_tokens   integer not null default 0 check (cache_read_tokens >= 0),
  cache_write_tokens  integer not null default 0 check (cache_write_tokens >= 0),
  model               text,
  created_at          timestamptz not null default now()
);

comment on table public.dantai_usage is
  'dantAI meter: one row per billable call (speech clip or draft). Inserted by the Edge Functions through app.record_dantai_usage. Holds no clinical content.';

create index dantai_usage_clinic_created_idx on public.dantai_usage (clinic_id, created_at);
create index dantai_usage_member_created_idx on public.dantai_usage (clinic_id, member_id, created_at);

alter table public.dantai_usage enable row level security;
revoke all on table public.dantai_usage from anon;

-- The owner sees the clinic's usage (it is the clinic's bill); every other member sees their own.
create policy dantai_usage_select on public.dantai_usage
  for select to authenticated
  using (
    clinic_id in (select app.clinic_ids_with_role('ownerDentist'))
    or (user_id = (select auth.uid()) and clinic_id in (select app.current_clinic_ids()))
  );

-- ---------------------------------------------------------------------------
-- 3. Gate
-- ---------------------------------------------------------------------------

-- Who may dictate: the roles that write clinical notes and prescriptions.
create or replace function app.dantai_gate(p_clinic uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  m public.clinic_members%rowtype;
begin
  select * into m
  from public.clinic_members as cm
  where cm.clinic_id = p_clinic
    and cm.user_id = (select auth.uid())
    and cm.is_active;
  if m.id is null then
    raise exception 'not a member of clinic %', p_clinic using errcode = 'insufficient_privilege';
  end if;
  if m.role not in ('ownerDentist', 'associateDentist', 'visitingSpecialist') then
    raise exception 'dantAI is for the clinic''s dentists' using errcode = 'insufficient_privilege';
  end if;
  if not exists (
    select 1 from public.clinic_addons as a
    where a.clinic_id = p_clinic and a.addon = 'dantai' and a.is_enabled
  ) then
    -- Its own SQLSTATE so the functions can tell "not switched on" from "not allowed".
    raise exception 'dantAI is not switched on for this clinic' using errcode = 'DA001';
  end if;
  return jsonb_build_object('memberId', m.id, 'role', m.role, 'userId', m.user_id);
end
$$;

-- ---------------------------------------------------------------------------
-- 4. Booking a call
-- ---------------------------------------------------------------------------

create or replace function app.record_dantai_usage(
  p_clinic uuid,
  p_member uuid,
  p_user uuid,
  p_session uuid,
  p_kind text,
  p_audio_ms integer default 0,
  p_input_tokens integer default 0,
  p_output_tokens integer default 0,
  p_cache_read_tokens integer default 0,
  p_cache_write_tokens integer default 0,
  p_model text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if not exists (
    select 1 from public.clinic_members as cm where cm.id = p_member and cm.clinic_id = p_clinic
  ) then
    raise exception 'member % is not of clinic %', p_member, p_clinic using errcode = 'foreign_key_violation';
  end if;
  insert into public.dantai_usage (
    clinic_id, member_id, user_id, session_id, kind, audio_ms, input_tokens, output_tokens,
    cache_read_tokens, cache_write_tokens, model)
  values (
    p_clinic, p_member, p_user, p_session, p_kind, greatest(coalesce(p_audio_ms, 0), 0),
    greatest(coalesce(p_input_tokens, 0), 0), greatest(coalesce(p_output_tokens, 0), 0),
    greatest(coalesce(p_cache_read_tokens, 0), 0), greatest(coalesce(p_cache_write_tokens, 0), 0),
    p_model)
  returning id into v_id;
  return v_id;
end
$$;

-- ---------------------------------------------------------------------------
-- 5. Status for the app
-- ---------------------------------------------------------------------------

-- The switch and this month's use. A month is an Indian month (00:00 IST on the 1st), like every
-- other date the clinic is billed by. The owner gets every member with usage; anyone else their own.
create or replace function app.get_dantai_status(p_clinic uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_from    timestamptz := date_trunc('month', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata';
  v_owner   boolean;
  v_members jsonb;
begin
  if not (p_clinic in (select app.current_clinic_ids())) then
    raise exception 'not a member of clinic %', p_clinic using errcode = 'insufficient_privilege';
  end if;
  v_owner := app.has_role(p_clinic, 'ownerDentist');
  select coalesce(jsonb_agg(row_json order by name), '[]'::jsonb) into v_members
  from (
    select cm.display_name as name,
           jsonb_build_object(
             'memberId', cm.id,
             'name', cm.display_name,
             'sessions', count(distinct u.session_id),
             'speechSeconds', ceil(coalesce(sum(u.audio_ms) filter (where u.kind = 'speech'), 0) / 1000.0)::integer,
             'drafts', count(*) filter (where u.kind = 'draft'),
             'inputTokens', coalesce(sum(u.input_tokens + u.cache_read_tokens + u.cache_write_tokens), 0),
             'outputTokens', coalesce(sum(u.output_tokens), 0)) as row_json
    from public.dantai_usage as u
    join public.clinic_members as cm on cm.id = u.member_id
    where u.clinic_id = p_clinic
      and u.created_at >= v_from
      and (v_owner or u.user_id = (select auth.uid()))
    group by cm.id, cm.display_name
  ) as per_member;
  return jsonb_build_object(
    'enabled', exists (
      select 1 from public.clinic_addons as a
      where a.clinic_id = p_clinic and a.addon = 'dantai' and a.is_enabled),
    'month', to_char(now() at time zone 'Asia/Kolkata', 'YYYY-MM'),
    'members', v_members);
end
$$;

revoke all on function app.dantai_gate(uuid) from public, anon;
revoke all on function app.get_dantai_status(uuid) from public, anon;
revoke all on function app.record_dantai_usage(uuid, uuid, uuid, uuid, text, integer, integer, integer, integer, integer, text)
  from public, anon, authenticated;
grant execute on function app.dantai_gate(uuid) to authenticated, service_role;
grant execute on function app.get_dantai_status(uuid) to authenticated, service_role;
grant execute on function app.record_dantai_usage(uuid, uuid, uuid, uuid, text, integer, integer, integer, integer, integer, text)
  to service_role;

-- ---------------------------------------------------------------------------
-- 6. Public wrappers (PostgREST exposes the public schema only)
-- ---------------------------------------------------------------------------

create or replace function public.dantai_gate(p_clinic uuid)
returns jsonb language sql stable set search_path = '' as
$$ select app.dantai_gate(p_clinic); $$;

create or replace function public.get_dantai_status(p_clinic uuid)
returns jsonb language sql stable set search_path = '' as
$$ select app.get_dantai_status(p_clinic); $$;

create or replace function public.record_dantai_usage(
  p_clinic uuid,
  p_member uuid,
  p_user uuid,
  p_session uuid,
  p_kind text,
  p_audio_ms integer default 0,
  p_input_tokens integer default 0,
  p_output_tokens integer default 0,
  p_cache_read_tokens integer default 0,
  p_cache_write_tokens integer default 0,
  p_model text default null
)
returns uuid language sql set search_path = '' as
$$ select app.record_dantai_usage(p_clinic, p_member, p_user, p_session, p_kind, p_audio_ms, p_input_tokens,
                                  p_output_tokens, p_cache_read_tokens, p_cache_write_tokens, p_model); $$;

revoke all on function public.dantai_gate(uuid) from public, anon;
revoke all on function public.get_dantai_status(uuid) from public, anon;
revoke all on function public.record_dantai_usage(uuid, uuid, uuid, uuid, text, integer, integer, integer, integer, integer, text)
  from public, anon, authenticated;
grant execute on function public.dantai_gate(uuid) to authenticated, service_role;
grant execute on function public.get_dantai_status(uuid) to authenticated, service_role;
grant execute on function public.record_dantai_usage(uuid, uuid, uuid, uuid, text, integer, integer, integer, integer, integer, text)
  to service_role;
