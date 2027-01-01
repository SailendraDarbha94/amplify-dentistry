-- smoke_account_requests.sql
-- Behavioural checks for 0023 (account requests from the website). Runs after smoke.sql and reuses its
-- accounts: user 1 owns clinic A and is made the platform admin here, user 2 owns clinic B and is not.

\set ON_ERROR_STOP on
\set QUIET on

-- The vendor's account, added by hand as on a real project ------------------------------------------------
insert into app.platform_admins (user_id, note) values ('11111111-1111-1111-1111-111111111111', 'smoke');

-- The form, with nobody signed in --------------------------------------------------------------------------
begin;
set local role anon;

do $$
declare
  v_seen integer;
  v_bad  text;
begin
  -- As typed: capitals, spaces around, runs of spaces inside.
  perform public.request_account('  Dentist@Example.COM ', '  Lakeside   Dental  Care ');
  -- The same address again, however it is written: still one request.
  perform public.request_account('dentist@example.com', 'Lakeside Dental');
  -- A second clinic, in another script.
  perform public.request_account('second@example.org', 'దంత వైద్యశాల');

  -- Not an email address, or not a clinic name: refused, nothing stored.
  foreach v_bad in array array['', 'no-at-sign', 'two@@example.com', 'a@b', 'spaces in@example.com',
                               '<script>@example.com', 'a@example.com, b@example.com']
  loop
    begin
      perform public.request_account(v_bad, 'Some Clinic');
      raise exception 'the address "%" must be refused', v_bad;
    exception when invalid_parameter_value then null;
    end;
  end loop;
  foreach v_bad in array array['', ' ', 'x', repeat('n', 121), E'Two\u0007Lines']
  loop
    begin
      perform public.request_account('third@example.com', v_bad);
      raise exception 'the clinic name "%" must be refused', v_bad;
    exception when invalid_parameter_value then null;
    end;
  end loop;
  begin
    perform public.request_account(null, null);
    raise exception 'nothing typed must be refused';
  exception when invalid_parameter_value then null;
  end;

  -- The visitor reads nothing back and reaches nothing else.
  begin
    select count(*) into v_seen from public.account_requests;
    raise exception 'a visitor must not read requests (saw %)', v_seen;
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.account_requests (email, clinic_name) values ('direct@example.com', 'Direct');
    raise exception 'a visitor must not insert requests directly';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.list_account_requests();
    raise exception 'a visitor must not list requests';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.decline_account_request(gen_random_uuid());
    raise exception 'a visitor must not decline requests';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.account_request_to_approve(gen_random_uuid());
    raise exception 'a visitor must not start an approval';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.record_account_approval(gen_random_uuid(), gen_random_uuid(), gen_random_uuid());
    raise exception 'a visitor must not book an approval';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.is_platform_admin();
    raise exception 'a visitor must not ask who is an admin';
  exception when insufficient_privilege then null;
  end;
end
$$;
commit;

-- What the form stored -------------------------------------------------------------------------------------
begin;
set local role service_role;
do $$
declare
  r       public.account_requests%rowtype;
  v_count integer;
begin
  select count(*) into v_count from public.account_requests;
  if v_count <> 2 then raise exception 'expected 2 requests, found %', v_count; end if;
  select * into r from public.account_requests where email = 'dentist@example.com';
  if r.clinic_name <> 'Lakeside Dental Care' then
    raise exception 'the clinic name keeps its words with single spaces, got "%"', r.clinic_name;
  end if;
  if r.status <> 'pending' or r.decided_at is not null or r.user_id is not null then
    raise exception 'a new request waits, undecided';
  end if;
end
$$;
commit;

-- A signed-in account that is not a platform admin: a clinic owner is nobody here ------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
do $$
declare
  v_seen integer;
  v_id   uuid;
begin
  if public.is_platform_admin() then raise exception 'user 2 is not a platform admin'; end if;
  begin
    perform public.list_account_requests();
    raise exception 'a clinic owner must not list requests';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.decline_account_request(gen_random_uuid());
    raise exception 'a clinic owner must not decline requests';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.account_request_to_approve(gen_random_uuid());
    raise exception 'a clinic owner must not start an approval';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.record_account_approval(gen_random_uuid(), gen_random_uuid(),
                                           '22222222-2222-2222-2222-222222222222');
    raise exception 'a signed-in account must not book an approval';
  exception when insufficient_privilege then null;
  end;
  begin
    select count(*) into v_seen from public.account_requests;
    raise exception 'a signed-in account must not read requests (saw %)', v_seen;
  exception when insufficient_privilege then null;
  end;
  begin
    select count(*) into v_seen from app.platform_admins;
    raise exception 'a signed-in account must not read the admin list (saw %)', v_seen;
  exception when insufficient_privilege then null;
  end;
  begin
    insert into app.platform_admins (user_id) values ('22222222-2222-2222-2222-222222222222');
    raise exception 'a signed-in account must not make itself an admin';
  exception when insufficient_privilege then null;
  end;
  -- Signed in, the form still works like for anyone.
  perform public.request_account('owner-b@example.com', 'Clinic B Dental');
end
$$;
commit;

-- The platform admin reads and declines ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$
declare
  v_ids    uuid[];
  v_emails text[];
  v_id     uuid;
  v_info   jsonb;
begin
  if not public.is_platform_admin() then raise exception 'user 1 is the platform admin'; end if;

  select array_agg(l.id), array_agg(l.email) into v_ids, v_emails from public.list_account_requests() as l;
  if array_length(v_ids, 1) <> 3 then raise exception 'the admin sees 3 requests, saw %', v_ids; end if;
  if exists (select 1 from public.list_account_requests() as l where l.status <> 'pending' or l.has_account) then
    raise exception 'all three wait and none has an account yet';
  end if;

  -- Decline the third; a second decline finds nothing waiting.
  select l.id into v_id from public.list_account_requests() as l where l.email = 'owner-b@example.com';
  if not public.decline_account_request(v_id) then raise exception 'a waiting request is declined'; end if;
  if public.decline_account_request(v_id) then raise exception 'a declined request is not declined again'; end if;
  if public.decline_account_request(gen_random_uuid()) then raise exception 'an unknown request is not declined'; end if;

  -- A declined request cannot be approved, an unknown one neither.
  begin
    perform public.account_request_to_approve(v_id);
    raise exception 'a declined request must not be approved';
  exception when sqlstate 'AR002' then null;
  end;
  begin
    perform public.account_request_to_approve(gen_random_uuid());
    raise exception 'an unknown request must not be approved';
  exception when sqlstate 'AR002' then null;
  end;

  -- A waiting one gives the function what it needs, and the admin is who the database says.
  select l.id into v_id from public.list_account_requests() as l where l.email = 'dentist@example.com';
  v_info := public.account_request_to_approve(v_id);
  if v_info ->> 'email' <> 'dentist@example.com' or v_info ->> 'clinicName' <> 'Lakeside Dental Care'
     or v_info ->> 'adminId' <> '11111111-1111-1111-1111-111111111111' then
    raise exception 'the approval details are wrong: %', v_info;
  end if;

  -- The admin cannot book the approval from the panel: only the function can, after the account exists.
  begin
    perform public.record_account_approval(v_id, '11111111-1111-1111-1111-111111111111',
                                           '11111111-1111-1111-1111-111111111111');
    raise exception 'an admin must not book an approval directly';
  exception when insufficient_privilege then null;
  end;
end
$$;
commit;

-- The function books the approval (service role), after it has made the account ---------------------------
insert into auth.users (id, email) values ('acc0acc0-0000-0000-0000-000000000004', 'dentist@example.com');

begin;
set local role service_role;
do $$
declare
  v_id uuid;
  r    public.account_requests%rowtype;
begin
  select id into v_id from public.account_requests where email = 'dentist@example.com';

  -- Not on the word of an account that is no admin.
  begin
    perform public.record_account_approval(v_id, 'acc0acc0-0000-0000-0000-000000000004',
                                           '22222222-2222-2222-2222-222222222222');
    raise exception 'an approval needs a platform admin';
  exception when invalid_parameter_value then null;
  end;

  if not public.record_account_approval(v_id, 'acc0acc0-0000-0000-0000-000000000004',
                                        '11111111-1111-1111-1111-111111111111') then
    raise exception 'a waiting request is approved';
  end if;
  -- Twice, or after a decline: nothing changes, and the answer says so.
  if public.record_account_approval(v_id, 'acc0acc0-0000-0000-0000-000000000004',
                                    '11111111-1111-1111-1111-111111111111') then
    raise exception 'an approved request is not approved again';
  end if;
  select id into v_id from public.account_requests where email = 'owner-b@example.com';
  if public.record_account_approval(v_id, 'acc0acc0-0000-0000-0000-000000000004',
                                    '11111111-1111-1111-1111-111111111111') then
    raise exception 'a declined request is not approved';
  end if;

  select * into r from public.account_requests where email = 'dentist@example.com';
  if r.status <> 'approved' or r.user_id <> 'acc0acc0-0000-0000-0000-000000000004'
     or r.decided_by <> '11111111-1111-1111-1111-111111111111' or r.decided_at is null then
    raise exception 'the approval is not on record';
  end if;
  select * into r from public.account_requests where email = 'owner-b@example.com';
  if r.status <> 'declined' or r.user_id is not null
     or r.decided_by <> '11111111-1111-1111-1111-111111111111' then
    raise exception 'the decline is not on record';
  end if;

  -- Approving made no clinic and no member: those come from the phone.
  if exists (select 1 from public.clinic_members where user_id = 'acc0acc0-0000-0000-0000-000000000004') then
    raise exception 'an approval must not create a member';
  end if;
end
$$;
commit;

-- After the decisions: the list, and asking again ----------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$
declare
  v_first  text;
  v_count  integer;
begin
  -- The waiting request comes first.
  select l.email into v_first from public.list_account_requests() as l limit 1;
  if v_first <> 'second@example.org' then raise exception 'waiting requests come first, got %', v_first; end if;
  if not (select l.has_account from public.list_account_requests() as l where l.email = 'dentist@example.com') then
    raise exception 'the approved address has an account';
  end if;

  -- The approved dentist asks again (a lost password, say): the admin sees it, marked as having an account.
  perform public.request_account('dentist@example.com', 'Lakeside Dental Care');
  select count(*) into v_count from public.list_account_requests() as l
   where l.email = 'dentist@example.com' and l.status = 'pending' and l.has_account;
  if v_count <> 1 then raise exception 'a new request from an address with an account is shown as such'; end if;

  -- A declined address may ask again too.
  perform public.request_account('owner-b@example.com', 'Clinic B Dental');
  select count(*) into v_count from public.list_account_requests() as l where l.email = 'owner-b@example.com';
  if v_count <> 2 then raise exception 'a declined address may ask again, found % rows', v_count; end if;
end
$$;
commit;

-- The form stops taking requests when too many arrive (checked on rows that are not kept) -----------------
begin;
do $$
declare
  i integer;
begin
  -- Up to the hourly limit: five are stored already, all within the hour.
  for i in 1 .. app.account_request_hourly_limit() - 5 loop
    perform public.request_account('flood' || i || '@example.com', 'Flood ' || i);
  end loop;
  begin
    perform public.request_account('one-too-many@example.com', 'One Too Many');
    raise exception 'the hourly limit must stop new requests';
  exception when sqlstate 'AR001' then null;
  end;
  -- An address that is already waiting still gets its quiet answer.
  perform public.request_account('flood1@example.com', 'Flood 1');

  -- An hour later the hourly count is clear, and the open limit is what stops the form.
  update public.account_requests set created_at = created_at - interval '2 hours';
  insert into public.account_requests (email, clinic_name)
  select 'open' || g || '@example.com', 'Open ' || g
    from generate_series(1, app.account_request_open_limit()) as g;
  update public.account_requests set created_at = created_at - interval '2 hours';
  begin
    perform public.request_account('after-the-open-limit@example.com', 'After The Limit');
    raise exception 'the open limit must stop new requests';
  exception when sqlstate 'AR001' then null;
  end;
end
$$;
rollback;

-- Row shapes the table itself refuses, whoever writes ---------------------------------------------------------
do $$
begin
  begin
    insert into public.account_requests (email, clinic_name) values ('Capital@example.com', 'Shape');
    raise exception 'an address with capitals must be refused by the table';
  exception when check_violation then null;
  end;
  begin
    insert into public.account_requests (email, clinic_name, status) values ('shape@example.com', 'Shape', 'approved');
    raise exception 'a decided request needs its decision time';
  exception when check_violation then null;
  end;
  begin
    insert into public.account_requests (email, clinic_name, user_id)
    values ('shape@example.com', 'Shape', 'acc0acc0-0000-0000-0000-000000000004');
    raise exception 'only an approved request carries an account';
  exception when check_violation then null;
  end;
end
$$;

-- An admin whose account is deleted is no admin, and the decisions stay on record -------------------------
begin;
insert into auth.users (id, email) values ('acc0acc0-0000-0000-0000-000000000005', 'former-admin@example.com');
insert into app.platform_admins (user_id) values ('acc0acc0-0000-0000-0000-000000000005');
update public.account_requests set decided_by = 'acc0acc0-0000-0000-0000-000000000005'
 where email = 'owner-b@example.com' and status = 'declined';
delete from auth.users where id = 'acc0acc0-0000-0000-0000-000000000005';
do $$
begin
  if exists (select 1 from app.platform_admins where user_id = 'acc0acc0-0000-0000-0000-000000000005') then
    raise exception 'a deleted account must leave the admin list';
  end if;
  if not exists (select 1 from public.account_requests
                  where email = 'owner-b@example.com' and status = 'declined' and decided_by is null) then
    raise exception 'a decision outlives the admin who made it';
  end if;
end
$$;
rollback;

select 'smoke account requests ok' as result;
