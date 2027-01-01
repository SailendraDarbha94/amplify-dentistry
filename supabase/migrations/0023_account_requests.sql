-- 0023_account_requests.sql
-- Account requests from the website. A dentist who wants an account leaves an email address and the
-- clinic's name on the website's form. The vendor reads the requests in the website's admin panel and
-- approves or declines each one. Approving creates the sign-in: the account-approve Edge Function
-- makes the account with a temporary password that it shows the vendor once and stores nowhere. The
-- dentist then sets the clinic up on the phone, through the app's own onboarding; nothing here
-- creates a clinic, a member or an add-on.
--   1. app.platform_admins: the accounts that may decide on requests. Not in the API and written by
--      nothing in the repository: the vendor adds a row by hand (docs/SETUP-CLOUD.md, section 15).
--   2. public.account_requests: one row per request. The API roles neither read nor write it; every
--      way in or out is one of the functions below.
--   3. request_account(p_email, p_clinic_name): the form. Anyone may call it, signed in or not, so it
--      checks the shape of both values, keeps one open request per address and stops taking requests
--      when too many arrive. Its answer never says whether an address is known.
--   4. is_platform_admin / list_account_requests / decline_account_request: the admin panel.
--   5. account_request_to_approve / record_account_approval: the two halves of an approval, around
--      the Edge Function's call that creates the account. The first runs under the admin's own JWT,
--      so the database decides who is asking; the second is the service role's.

-- ---------------------------------------------------------------------------
-- 1. Who may decide
-- ---------------------------------------------------------------------------

create table app.platform_admins (
  user_id   uuid primary key references auth.users (id) on delete cascade,
  note      text,
  added_at  timestamptz not null default now()
);

comment on table app.platform_admins is
  'Accounts that may read and decide on account requests (the vendor). Rows are added by hand in the SQL editor; nothing in the API writes here.';

revoke all on table app.platform_admins from public, anon, authenticated;
grant select, insert, update, delete on table app.platform_admins to service_role;

create or replace function app.is_platform_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from app.platform_admins as a where a.user_id = (select auth.uid())
  );
$$;

revoke all on function app.is_platform_admin() from public, anon;
grant execute on function app.is_platform_admin() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Requests
-- ---------------------------------------------------------------------------

create table public.account_requests (
  id           uuid primary key default gen_random_uuid(),
  -- Lower case, and plain enough that the sign-in service takes it as it is.
  email        text not null check (
                 length(email) <= 254
                 and email ~ '^[a-z0-9._%+-]{1,64}@[a-z0-9-]{1,63}(\.[a-z0-9-]{1,63})+$'),
  -- As typed, with runs of spaces made one: any script, no line breaks or other control characters.
  clinic_name  text not null check (
                 length(clinic_name) between 2 and 120
                 and clinic_name = btrim(clinic_name)
                 and clinic_name !~ '[[:cntrl:]]'),
  status       text not null default 'pending' check (status in ('pending', 'approved', 'declined')),
  created_at   timestamptz not null default now(),
  decided_at   timestamptz,
  decided_by   uuid references auth.users (id) on delete set null,
  -- The account an approval created.
  user_id      uuid references auth.users (id) on delete set null,
  check ((status = 'pending') = (decided_at is null)),
  check (user_id is null or status = 'approved')
);

comment on table public.account_requests is
  'Requests for an account from the website''s form: an email address and a clinic name, decided by a platform admin. No API access; written through request_account, decline_account_request and record_account_approval.';

-- One open request per address: the form sent twice is one request.
create unique index account_requests_one_pending_idx on public.account_requests (email)
  where status = 'pending';
create index account_requests_created_idx on public.account_requests (created_at);

-- No policy: with row level security on, the API roles see and write nothing here.
alter table public.account_requests enable row level security;
revoke all on table public.account_requests from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. The form
-- ---------------------------------------------------------------------------

-- New requests taken in an hour, and open requests held at once. The form is public, so these are
-- what stops a script from filling the table; a clinic-by-clinic pilot is far below both.
create or replace function app.account_request_hourly_limit()
returns integer language sql immutable set search_path = '' as
$$ select 30; $$;

create or replace function app.account_request_open_limit()
returns integer language sql immutable set search_path = '' as
$$ select 300; $$;

revoke all on function app.account_request_hourly_limit() from public, anon;
revoke all on function app.account_request_open_limit() from public, anon;
grant execute on function app.account_request_hourly_limit() to authenticated, service_role;
grant execute on function app.account_request_open_limit() to authenticated, service_role;

-- In the public schema itself, not a wrapper over app.*: the anonymous role has no use of the app schema.
create or replace function public.request_account(p_email text, p_clinic_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email  text := lower(btrim(coalesce(p_email, '')));
  v_name   text := btrim(regexp_replace(coalesce(p_clinic_name, ''), '[[:space:]]+', ' ', 'g'));
begin
  if length(v_email) > 254
     or v_email !~ '^[a-z0-9._%+-]{1,64}@[a-z0-9-]{1,63}(\.[a-z0-9-]{1,63})+$' then
    raise exception 'that is not an email address' using errcode = 'invalid_parameter_value';
  end if;
  if length(v_name) < 2 or length(v_name) > 120 or v_name ~ '[[:cntrl:]]' then
    raise exception 'the clinic name must be 2 to 120 characters' using errcode = 'invalid_parameter_value';
  end if;

  -- One caller at a time from here, so two requests cannot both pass the counts below.
  perform pg_advisory_xact_lock(hashtextextended('public.account_requests', 0));

  -- Already waiting: nothing to add, and the same answer as a new request.
  if exists (
    select 1 from public.account_requests as r where r.email = v_email and r.status = 'pending'
  ) then
    return;
  end if;

  -- Its own SQLSTATE, so the form can say "try again later" rather than "check what you typed".
  if (select count(*) from public.account_requests as r where r.created_at > now() - interval '1 hour')
       >= app.account_request_hourly_limit()
     or (select count(*) from public.account_requests as r where r.status = 'pending')
       >= app.account_request_open_limit() then
    raise exception 'too many requests at the moment' using errcode = 'AR001';
  end if;

  insert into public.account_requests (email, clinic_name) values (v_email, v_name);
end
$$;

revoke all on function public.request_account(text, text) from public;
grant execute on function public.request_account(text, text) to anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. The admin panel
-- ---------------------------------------------------------------------------

create or replace function app.require_platform_admin()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
begin
  if v_user is null or not app.is_platform_admin() then
    raise exception 'account requests are for a platform admin' using errcode = 'insufficient_privilege';
  end if;
  return v_user;
end
$$;

-- Open requests first, oldest first; then the decided ones, newest first. has_account: an account
-- with this address exists already (approved here, or made in the dashboard), so approving would
-- create nothing.
create or replace function app.list_account_requests()
returns table (
  id           uuid,
  email        text,
  clinic_name  text,
  status       text,
  created_at   timestamptz,
  decided_at   timestamptz,
  has_account  boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform app.require_platform_admin();
  return query
    select r.id, r.email, r.clinic_name, r.status, r.created_at, r.decided_at,
           exists (select 1 from auth.users as u where u.email = r.email)
    from public.account_requests as r
    order by (r.status <> 'pending'),
             case when r.status = 'pending' then r.created_at end asc,
             r.decided_at desc
    limit 500;
end
$$;

-- True when a waiting request was declined; false when there was none to decline (decided already,
-- or no such request).
create or replace function app.decline_account_request(p_request uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := app.require_platform_admin();
  v_rows  integer;
begin
  update public.account_requests as r
     set status = 'declined', decided_at = now(), decided_by = v_admin
   where r.id = p_request and r.status = 'pending';
  get diagnostics v_rows = row_count;
  return v_rows = 1;
end
$$;

-- ---------------------------------------------------------------------------
-- 5. Approving
-- ---------------------------------------------------------------------------

-- What the Edge Function needs to create the account, given only to a platform admin and only for
-- a request that is still waiting. Its own SQLSTATE when the request is not waiting, so the panel
-- can say so.
create or replace function app.account_request_to_approve(p_request uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_admin uuid := app.require_platform_admin();
  r       public.account_requests%rowtype;
begin
  select * into r from public.account_requests as q where q.id = p_request;
  if r.id is null or r.status <> 'pending' then
    raise exception 'this request is not waiting for a decision' using errcode = 'AR002';
  end if;
  return jsonb_build_object('email', r.email, 'clinicName', r.clinic_name, 'adminId', v_admin);
end
$$;

-- Books the approval once the account exists. True when the request was still waiting; false when
-- someone decided it in between, and then the function removes the account it has just made.
create or replace function app.record_account_approval(p_request uuid, p_user uuid, p_admin uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  if p_user is null or p_admin is null
     or not exists (select 1 from app.platform_admins as a where a.user_id = p_admin) then
    raise exception 'an approval needs the account and a platform admin' using errcode = 'invalid_parameter_value';
  end if;
  update public.account_requests as r
     set status = 'approved', decided_at = now(), decided_by = p_admin, user_id = p_user
   where r.id = p_request and r.status = 'pending';
  get diagnostics v_rows = row_count;
  return v_rows = 1;
end
$$;

revoke all on function app.require_platform_admin() from public, anon;
revoke all on function app.list_account_requests() from public, anon;
revoke all on function app.decline_account_request(uuid) from public, anon;
revoke all on function app.account_request_to_approve(uuid) from public, anon;
revoke all on function app.record_account_approval(uuid, uuid, uuid) from public, anon, authenticated;
grant execute on function app.require_platform_admin() to authenticated, service_role;
grant execute on function app.list_account_requests() to authenticated, service_role;
grant execute on function app.decline_account_request(uuid) to authenticated, service_role;
grant execute on function app.account_request_to_approve(uuid) to authenticated, service_role;
grant execute on function app.record_account_approval(uuid, uuid, uuid) to service_role;

-- Public wrappers (PostgREST exposes the public schema only).
create or replace function public.is_platform_admin()
returns boolean language sql stable set search_path = '' as
$$ select app.is_platform_admin(); $$;

create or replace function public.list_account_requests()
returns table (
  id           uuid,
  email        text,
  clinic_name  text,
  status       text,
  created_at   timestamptz,
  decided_at   timestamptz,
  has_account  boolean
)
language sql stable set search_path = '' as
$$ select * from app.list_account_requests(); $$;

create or replace function public.decline_account_request(p_request uuid)
returns boolean language sql set search_path = '' as
$$ select app.decline_account_request(p_request); $$;

create or replace function public.account_request_to_approve(p_request uuid)
returns jsonb language sql stable set search_path = '' as
$$ select app.account_request_to_approve(p_request); $$;

create or replace function public.record_account_approval(p_request uuid, p_user uuid, p_admin uuid)
returns boolean language sql set search_path = '' as
$$ select app.record_account_approval(p_request, p_user, p_admin); $$;

revoke all on function public.is_platform_admin() from public, anon;
revoke all on function public.list_account_requests() from public, anon;
revoke all on function public.decline_account_request(uuid) from public, anon;
revoke all on function public.account_request_to_approve(uuid) from public, anon;
revoke all on function public.record_account_approval(uuid, uuid, uuid) from public, anon, authenticated;
grant execute on function public.is_platform_admin() to authenticated, service_role;
grant execute on function public.list_account_requests() to authenticated, service_role;
grant execute on function public.decline_account_request(uuid) to authenticated, service_role;
grant execute on function public.account_request_to_approve(uuid) to authenticated, service_role;
grant execute on function public.record_account_approval(uuid, uuid, uuid) to service_role;
