-- 0013_register_device.sql
-- Device registration and heartbeat through one RPC, so the devices row of a phone shared by members of a
-- clinic follows whoever is signed in on it.
--   0008 lets a member insert only a row with their own user_id and update a row only while it is theirs
--   (owners may update any). When receptionist S signs in on Dr O's phone D (row D, user_id O), the app's
--   upsert {id: D, user_id: S} is refused with 42501, and so is every heartbeat after it, so the clinic's
--   device list keeps D as O's with a frozen last_seen_at.
--   app.register_device(p_id, p_clinic, p_platform, p_app_version, p_is_primary)  any active member of
--   p_clinic: inserts or updates the row. user_id becomes the caller and last_seen_at the server clock.
--   is_primary is the clinic owner's to set (p_is_primary, null keeps it; one primary per clinic, the
--   devices_one_primary_per_clinic index refuses a second with unique_violation); for anyone else an
--   existing row keeps its flag and a new row starts without it. A row registered to another clinic is
--   refused, so a member of one clinic cannot move or claim another clinic's device. The update is
--   audited by the devices row trigger (actor = the caller, device_id = the device unless the request
--   set app.device_id).
-- The 0008 table policies are unchanged; the app writes devices only through this RPC from this release.

create or replace function app.register_device(
  p_id           uuid,
  p_clinic       uuid,
  p_platform     text,
  p_app_version  text default '',
  p_is_primary   boolean default null
)
returns public.devices
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user   uuid := (select auth.uid());
  v_owner  boolean;
  v_row    public.devices;
begin
  if v_user is null then
    raise exception 'sign in to register a device' using errcode = 'insufficient_privilege';
  end if;
  if p_id is null or p_clinic is null then
    raise exception 'a device id and a clinic are required' using errcode = 'invalid_parameter_value';
  end if;
  if not exists (
       select 1
         from public.clinic_members as m
        where m.clinic_id = p_clinic
          and m.user_id = v_user
          and m.is_active) then
    raise exception 'only an active member of clinic % may register a device there', p_clinic
      using errcode = 'insufficient_privilege';
  end if;
  v_owner := app.has_role(p_clinic, 'ownerDentist');

  if coalesce(current_setting('app.device_id', true), '') = '' then
    perform set_config('app.device_id', p_id::text, true);
  end if;

  insert into public.devices as d (id, clinic_id, user_id, platform, app_version, last_seen_at, is_primary)
  values (p_id, p_clinic, v_user, p_platform, coalesce(p_app_version, ''), now(),
          v_owner and coalesce(p_is_primary, false))
  on conflict (id) do update
     set user_id      = excluded.user_id,
         platform     = excluded.platform,
         app_version  = excluded.app_version,
         last_seen_at = excluded.last_seen_at,
         is_primary   = case when v_owner and p_is_primary is not null then p_is_primary else d.is_primary end
   where d.clinic_id = excluded.clinic_id
  returning * into v_row;

  -- The conflict update is skipped (no row returned) when the id belongs to another clinic.
  if v_row.id is null then
    raise exception 'device % is registered to another clinic', p_id using errcode = 'insufficient_privilege';
  end if;
  return v_row;
end
$$;

revoke all on function app.register_device(uuid, uuid, text, text, boolean) from public, anon;
grant execute on function app.register_device(uuid, uuid, text, text, boolean) to authenticated, service_role;

-- PostgREST-facing wrapper (schema public). Same grants as the app.* function it calls.
create or replace function public.register_device(
  p_id           uuid,
  p_clinic       uuid,
  p_platform     text,
  p_app_version  text default '',
  p_is_primary   boolean default null
)
returns public.devices language sql set search_path = '' as
$$ select * from app.register_device(p_id, p_clinic, p_platform, p_app_version, p_is_primary); $$;

revoke all on function public.register_device(uuid, uuid, text, text, boolean) from public, anon;
grant execute on function public.register_device(uuid, uuid, text, text, boolean) to authenticated, service_role;
