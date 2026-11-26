-- smoke_dantai.sql
-- Behavioural checks for 0015 (dantAI add-on switch, usage meter, gate and status). Runs after smoke.sql
-- and reuses its fixtures: clinic A (owner user 1, associate user 3), clinic B (owner user 2). Adds a
-- receptionist of clinic A (user 6), who is a member but not a clinician.

\set ON_ERROR_STOP on
\set QUIET on

insert into auth.users (id, phone) values
  ('66666666-6666-6666-6666-666666666666', '+919000000006');

insert into public.clinic_members (id, clinic_id, user_id, display_name, role, phone)
values ('aaaaaaaa-0000-0000-0000-00000000000e', 'aaaaaaaa-0000-0000-0000-000000000001',
        '66666666-6666-6666-6666-666666666666', 'Front Desk', 'receptionist', '+919000000006');

-- Before the add-on is switched on ------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

do $$
declare
  s jsonb;
begin
  s := public.get_dantai_status('aaaaaaaa-0000-0000-0000-000000000001');
  if (s ->> 'enabled')::boolean then raise exception 'add-on must be off by default'; end if;
  if jsonb_array_length(s -> 'members') <> 0 then raise exception 'no usage expected yet'; end if;
  if (s ->> 'month') !~ '^\d{4}-\d{2}$' then raise exception 'month should be YYYY-MM, got %', s ->> 'month'; end if;

  begin
    perform public.dantai_gate('aaaaaaaa-0000-0000-0000-000000000001');
    raise exception 'gate must refuse a clinic without the add-on';
  exception when sqlstate 'DA001' then null;
  end;

  -- A member cannot switch the add-on on, and cannot book usage.
  begin
    insert into public.clinic_addons (clinic_id, addon) values ('aaaaaaaa-0000-0000-0000-000000000001', 'dantai');
    raise exception 'an owner must not be able to switch the add-on on';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.record_dantai_usage(
      'aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000a',
      '11111111-1111-1111-1111-111111111111', gen_random_uuid(), 'speech', 4000);
    raise exception 'a signed-in user must not be able to book usage';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.dantai_usage (clinic_id, member_id, session_id, kind)
    values ('aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000a', gen_random_uuid(), 'draft');
    raise exception 'a signed-in user must not be able to insert usage';
  exception when insufficient_privilege then null;
  end;
end
$$;
commit;

-- The vendor switches it on for clinic A and the functions book some calls ----------------------------
begin;
set local role service_role;

insert into public.clinic_addons (clinic_id, addon, note)
values ('aaaaaaaa-0000-0000-0000-000000000001', 'dantai', 'pilot');

do $$
declare
  v_owner_session uuid := 'dddddddd-0000-0000-0000-000000000001';
  v_assoc_session uuid := 'dddddddd-0000-0000-0000-000000000002';
begin
  -- Owner: one dictation, two clips (12.4 s and 8.1 s) and two drafts.
  perform public.record_dantai_usage(
    'aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000a',
    '11111111-1111-1111-1111-111111111111', v_owner_session, 'speech', 12400);
  perform public.record_dantai_usage(
    'aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000a',
    '11111111-1111-1111-1111-111111111111', v_owner_session, 'speech', 8100);
  perform public.record_dantai_usage(
    'aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000a',
    '11111111-1111-1111-1111-111111111111', v_owner_session, 'draft', 0, 900, 400, 3000, 0, 'claude-opus-5-5');
  perform public.record_dantai_usage(
    'aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000a',
    '11111111-1111-1111-1111-111111111111', v_owner_session, 'draft', 0, 1100, 500, 3000, 0, 'claude-opus-5-5');
  -- Associate: one dictation, one clip, one draft.
  perform public.record_dantai_usage(
    'aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000b',
    '33333333-3333-3333-3333-333333333333', v_assoc_session, 'speech', 5000);
  perform public.record_dantai_usage(
    'aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000b',
    '33333333-3333-3333-3333-333333333333', v_assoc_session, 'draft', 0, 700, 300, 0, 3000, 'claude-opus-5-5');
  -- Last month's call must not count towards this month.
  insert into public.dantai_usage (clinic_id, member_id, user_id, session_id, kind, audio_ms, created_at)
  values ('aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000a',
          '11111111-1111-1111-1111-111111111111', gen_random_uuid(), 'speech', 60000,
          (date_trunc('month', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata') - interval '1 second');

  -- A member of another clinic cannot be booked against this one.
  begin
    perform public.record_dantai_usage(
      'aaaaaaaa-0000-0000-0000-000000000001',
      (select id from public.clinic_members where user_id = '22222222-2222-2222-2222-222222222222' limit 1),
      '22222222-2222-2222-2222-222222222222', gen_random_uuid(), 'speech', 1000);
    raise exception 'usage must not be booked to a member of another clinic';
  exception when foreign_key_violation then null;
  end;
  -- Unknown kinds are refused.
  begin
    perform public.record_dantai_usage(
      'aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-00000000000a',
      '11111111-1111-1111-1111-111111111111', gen_random_uuid(), 'video', 1000);
    raise exception 'unknown usage kind must be refused';
  exception when check_violation then null;
  end;
end
$$;
commit;

-- Owner: passes the gate, sees every member's usage ----------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

do $$
declare
  g jsonb;
  s jsonb;
  owner_row jsonb;
  assoc_row jsonb;
  n integer;
begin
  g := public.dantai_gate('aaaaaaaa-0000-0000-0000-000000000001');
  if g ->> 'memberId' <> 'aaaaaaaa-0000-0000-0000-00000000000a' then raise exception 'gate should name the owner member, got %', g; end if;
  if g ->> 'role' <> 'ownerDentist' then raise exception 'gate should return the role'; end if;

  s := public.get_dantai_status('aaaaaaaa-0000-0000-0000-000000000001');
  if not (s ->> 'enabled')::boolean then raise exception 'add-on should be on'; end if;
  if jsonb_array_length(s -> 'members') <> 2 then raise exception 'owner should see two members, got %', s -> 'members'; end if;
  select m into owner_row from jsonb_array_elements(s -> 'members') as m where m ->> 'name' = 'Dr. Owner';
  select m into assoc_row from jsonb_array_elements(s -> 'members') as m where m ->> 'name' = 'Dr. Associate';
  if (owner_row ->> 'sessions')::int <> 1 then raise exception 'owner sessions: %', owner_row; end if;
  -- 12.4 s + 8.1 s = 20.5 s, rounded up; last month's minute is not counted.
  if (owner_row ->> 'speechSeconds')::int <> 21 then raise exception 'owner speech seconds: %', owner_row; end if;
  if (owner_row ->> 'drafts')::int <> 2 then raise exception 'owner drafts: %', owner_row; end if;
  if (owner_row ->> 'inputTokens')::int <> 8000 then raise exception 'owner input tokens (with cache): %', owner_row; end if;
  if (owner_row ->> 'outputTokens')::int <> 900 then raise exception 'owner output tokens: %', owner_row; end if;
  if (assoc_row ->> 'speechSeconds')::int <> 5 then raise exception 'associate speech seconds: %', assoc_row; end if;
  if (assoc_row ->> 'inputTokens')::int <> 3700 then raise exception 'associate input tokens: %', assoc_row; end if;

  select count(*) into n from public.dantai_usage;
  if n <> 7 then raise exception 'owner should read all 7 usage rows of the clinic, got %', n; end if;
  select count(*) into n from public.clinic_addons;
  if n <> 1 then raise exception 'owner should read the add-on row'; end if;

  -- Nobody rewrites the meter or the switch through the API.
  update public.dantai_usage set audio_ms = 0;
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'usage rows must not be updatable'; end if;
  delete from public.dantai_usage;
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'usage rows must not be deletable'; end if;
  update public.clinic_addons set is_enabled = false;
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'the add-on switch must not be writable by a member'; end if;
end
$$;
commit;

-- Associate: passes the gate, sees only their own usage --------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';

do $$
declare
  g jsonb;
  s jsonb;
  n integer;
begin
  g := public.dantai_gate('aaaaaaaa-0000-0000-0000-000000000001');
  if g ->> 'memberId' <> 'aaaaaaaa-0000-0000-0000-00000000000b' then raise exception 'gate should name the associate'; end if;
  s := public.get_dantai_status('aaaaaaaa-0000-0000-0000-000000000001');
  if jsonb_array_length(s -> 'members') <> 1 then raise exception 'associate should see one row, got %', s -> 'members'; end if;
  if s -> 'members' -> 0 ->> 'name' <> 'Dr. Associate' then raise exception 'associate should see their own row'; end if;
  select count(*) into n from public.dantai_usage;
  if n <> 2 then raise exception 'associate should read 2 usage rows, got %', n; end if;
end
$$;
commit;

-- Receptionist: a member, but not a clinician -------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';

do $$
declare
  s jsonb;
begin
  begin
    perform public.dantai_gate('aaaaaaaa-0000-0000-0000-000000000001');
    raise exception 'gate must refuse a receptionist';
  exception when insufficient_privilege then null;
  end;
  -- The status page still opens: the switch is visible, there is no usage of their own.
  s := public.get_dantai_status('aaaaaaaa-0000-0000-0000-000000000001');
  if not (s ->> 'enabled')::boolean then raise exception 'receptionist should see the switch'; end if;
  if jsonb_array_length(s -> 'members') <> 0 then raise exception 'receptionist has no usage'; end if;
end
$$;
commit;

-- Another clinic: no gate, no status, no rows -------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

do $$
declare
  n integer;
  v_clinic_b uuid;
begin
  begin
    perform public.dantai_gate('aaaaaaaa-0000-0000-0000-000000000001');
    raise exception 'gate must refuse a non-member';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.get_dantai_status('aaaaaaaa-0000-0000-0000-000000000001');
    raise exception 'status must refuse a non-member';
  exception when insufficient_privilege then null;
  end;
  select count(*) into n from public.dantai_usage;
  if n <> 0 then raise exception 'clinic B owner must not read clinic A usage'; end if;
  select count(*) into n from public.clinic_addons;
  if n <> 0 then raise exception 'clinic B owner must not read clinic A add-ons'; end if;

  -- Their own clinic has no add-on: the gate says "not switched on", not "not allowed".
  select clinic_id into v_clinic_b from public.clinic_members
  where user_id = '22222222-2222-2222-2222-222222222222' limit 1;
  begin
    perform public.dantai_gate(v_clinic_b);
    raise exception 'gate must refuse clinic B (add-on off)';
  exception when sqlstate 'DA001' then null;
  end;
end
$$;
commit;

-- Switched off again: the gate closes, the usage stays ------------------------------------------------
begin;
set local role service_role;
update public.clinic_addons set is_enabled = false
where clinic_id = 'aaaaaaaa-0000-0000-0000-000000000001' and addon = 'dantai';
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

do $$
declare
  s jsonb;
begin
  begin
    perform public.dantai_gate('aaaaaaaa-0000-0000-0000-000000000001');
    raise exception 'gate must refuse once the add-on is switched off';
  exception when sqlstate 'DA001' then null;
  end;
  s := public.get_dantai_status('aaaaaaaa-0000-0000-0000-000000000001');
  if (s ->> 'enabled')::boolean then raise exception 'status should show the add-on off'; end if;
  if jsonb_array_length(s -> 'members') <> 2 then raise exception 'usage must stay visible after switching off'; end if;
end
$$;
commit;
select 'smoke dantai ok' as result;
