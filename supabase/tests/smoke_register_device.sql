-- smoke_register_device.sql
-- Behavioural checks for 0013 (register_device). Runs after smoke_member_invites.sql and reuses its
-- fixtures: clinic A (owner user 1, associate user 3, visiting specialist user 5, and user 4, unlinked
-- there, so a former member), clinic B (owner user 2), and device d1, registered by user 1 as clinic A's
-- primary device (smoke_sync_whatsapp.sql).

\set ON_ERROR_STOP on
\set QUIET on

-- The associate signs in on the owner's phone d1: the row moves to them, the primary flag stays ---------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';

-- What 0008 alone refuses (and still does): the app's old direct upsert of another account's row.
do $$
begin
  insert into public.devices (id, clinic_id, user_id, platform, app_version, is_primary)
  values ('aaaaaaaa-0000-0000-0000-0000000000d1', 'aaaaaaaa-0000-0000-0000-000000000001',
          '33333333-3333-3333-3333-333333333333', 'android', '0.2.0', false)
  on conflict (id) do update
     set user_id = excluded.user_id, app_version = excluded.app_version, is_primary = excluded.is_primary;
  raise exception 'the 0008 policies should still refuse a direct takeover by a non-owner';
exception when insufficient_privilege then null;
end
$$;

-- The registration after the link (the phone's device.primary setting names d1, so it asks for the flag).
do $$
declare
  r public.devices;
  n integer;
begin
  select * into r from public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                              'aaaaaaaa-0000-0000-0000-000000000001', 'android', '0.2.0', true);
  if r.user_id <> '33333333-3333-3333-3333-333333333333' then
    raise exception 'the row should follow the signed-in account, got %', r.user_id;
  end if;
  if r.clinic_id <> 'aaaaaaaa-0000-0000-0000-000000000001' then raise exception 'the clinic must not change'; end if;
  if not r.is_primary then raise exception 'the primary flag should stay on d1'; end if;
  if r.app_version <> '0.2.0' or r.platform <> 'android' then raise exception 'version and platform should be updated'; end if;
  if r.last_seen_at <> now() then raise exception 'last_seen_at should be the server clock, got %', r.last_seen_at; end if;

  select count(*) into n from public.audit_events
  where entity_type = 'devices' and entity_id = 'aaaaaaaa-0000-0000-0000-0000000000d1' and action = 'update'
    and actor_id = '33333333-3333-3333-3333-333333333333' and device_id = 'aaaaaaaa-0000-0000-0000-0000000000d1'
    and before ->> 'user_id' = '11111111-1111-1111-1111-111111111111'
    and after ->> 'user_id' = '33333333-3333-3333-3333-333333333333';
  if n <> 1 then raise exception 'the takeover should leave one audit row under the associate, got %', n; end if;
end
$$;

-- The heartbeat after a push (no primary argument): the flag is kept, the version follows.
do $$
declare
  r public.devices;
begin
  select * into r from public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                              'aaaaaaaa-0000-0000-0000-000000000001', 'android', '0.2.1');
  if not r.is_primary or r.app_version <> '0.2.1' then raise exception 'the heartbeat must keep the flag'; end if;
end
$$;

-- A non-owner cannot clear the flag either.
do $$
declare
  r public.devices;
begin
  select * into r from public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                              'aaaaaaaa-0000-0000-0000-000000000001', 'android', '0.2.1', false);
  if not r.is_primary then raise exception 'a non-owner must not clear the primary flag'; end if;
end
$$;

do $$
begin
  perform public.register_device(null, 'aaaaaaaa-0000-0000-0000-000000000001', 'android', '0.2.1');
  raise exception 'a registration without a device id should have been rejected';
exception when invalid_parameter_value then null;
end
$$;
commit;

-- A non-owner's new phone starts without the flag, even when it asks for it --------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '55555555-5555-5555-5555-555555555555';
do $$
declare
  r public.devices;
begin
  -- Applying the request would break the one-primary index (d1 holds the flag); it is not applied.
  select * into r from public.register_device('aaaaaaaa-0000-0000-0000-0000000000d2',
                                              'aaaaaaaa-0000-0000-0000-000000000001', 'ios', '0.2.0', true);
  if r.is_primary then raise exception 'a non-owner must not set the primary flag'; end if;
  if r.user_id <> '55555555-5555-5555-5555-555555555555' then raise exception 'the new row belongs to the caller'; end if;
end
$$;
commit;

-- The owner signs in on d1 again: the row comes back; the flag is the owner's to set, one per clinic --------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$
declare
  r public.devices;
begin
  select * into r from public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                              'aaaaaaaa-0000-0000-0000-000000000001', 'android', '0.3.0', true);
  if r.user_id <> '11111111-1111-1111-1111-111111111111' or not r.is_primary then
    raise exception 'the owner should take d1 back as the primary device';
  end if;

  begin
    perform public.register_device('aaaaaaaa-0000-0000-0000-0000000000d2',
                                   'aaaaaaaa-0000-0000-0000-000000000001', 'ios', '0.2.0', true);
    raise exception 'a second primary device in clinic A should have been refused';
  exception when unique_violation then null;
  end;

  select * into r from public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                              'aaaaaaaa-0000-0000-0000-000000000001', 'android', '0.3.0', false);
  if r.is_primary then raise exception 'the owner may clear the primary flag'; end if;
  select * into r from public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                              'aaaaaaaa-0000-0000-0000-000000000001', 'android', '0.3.0', true);
  if not r.is_primary then raise exception 'the owner may set the primary flag again'; end if;
end
$$;
commit;

-- Non-members are refused and change nothing ---------------------------------------------------------------
-- Another clinic's owner: neither in clinic A, nor by naming their own clinic for clinic A's device id.
begin;
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
do $$
begin
  perform public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                 'aaaaaaaa-0000-0000-0000-000000000001', 'android', '9.9.9', false);
  raise exception 'a non-member must not register a device in clinic A';
exception when insufficient_privilege then null;
end
$$;
do $$
begin
  perform public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                 'bbbbbbbb-0000-0000-0000-000000000001', 'android', '9.9.9', false);
  raise exception 'clinic A''s device must not move to clinic B';
exception when insufficient_privilege then null;
end
$$;
commit;

-- The member unlinked in smoke_member_invites.sql.
begin;
set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
do $$
begin
  perform public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                 'aaaaaaaa-0000-0000-0000-000000000001', 'android', '9.9.9');
  raise exception 'an unlinked former member must not register a device';
exception when insufficient_privilege then null;
end
$$;
commit;

-- A deactivated member (rolled back).
begin;
update public.clinic_members set is_active = false where id = 'aaaaaaaa-0000-0000-0000-00000000000d';
set local role authenticated;
set local request.jwt.claim.sub = '55555555-5555-5555-5555-555555555555';
do $$
begin
  perform public.register_device('aaaaaaaa-0000-0000-0000-0000000000d2',
                                 'aaaaaaaa-0000-0000-0000-000000000001', 'ios', '9.9.9');
  raise exception 'a deactivated member must not register a device';
exception when insufficient_privilege then null;
end
$$;
rollback;

-- Signed out: no JWT, and anon.
begin;
set local role authenticated;
do $$
begin
  perform public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                 'aaaaaaaa-0000-0000-0000-000000000001', 'android', '9.9.9');
  raise exception 'a request without a JWT must not register a device';
exception when insufficient_privilege then null;
end
$$;
commit;
begin;
set local role anon;
do $$
begin
  perform public.register_device('aaaaaaaa-0000-0000-0000-0000000000d1',
                                 'aaaaaaaa-0000-0000-0000-000000000001', 'android', '9.9.9');
  raise exception 'anon must not be able to call register_device';
exception when insufficient_privilege then null;
end
$$;
commit;

do $$
declare
  r public.devices;
  n integer;
begin
  select * into r from public.devices where id = 'aaaaaaaa-0000-0000-0000-0000000000d1';
  if r.clinic_id <> 'aaaaaaaa-0000-0000-0000-000000000001' or r.user_id <> '11111111-1111-1111-1111-111111111111'
     or r.app_version <> '0.3.0' or not r.is_primary then
    raise exception 'refused calls must leave d1 as the owner left it: %', row_to_json(r);
  end if;
  select count(*) into n from public.devices where clinic_id = 'aaaaaaaa-0000-0000-0000-000000000001' and is_primary;
  if n <> 1 then raise exception 'clinic A should have exactly one primary device, got %', n; end if;
end
$$;

select 'smoke register_device ok' as result;
