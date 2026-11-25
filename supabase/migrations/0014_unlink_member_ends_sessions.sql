-- 0014_unlink_member_ends_sessions.sql
-- unlink_member (0012) cleared clinic_members.user_id but left the unlinked account signed in: its refresh
-- tokens stayed valid, so a lost phone that was still signed in came back into the clinic as soon as the
-- same account was invited again (0010's claim accepts any account for an unbound member row).
--   app.unlink_member(p_member) now also ends every session of the unlinked account: its rows in
--   auth.sessions and auth.refresh_tokens are deleted, so no phone can renew its access token and each
--   one must sign in again. Access tokens already issued stay valid until they expire (the project's JWT
--   expiry, one hour by default); while the member is unlinked they see nothing of the clinic. The
--   account's sessions on any other clinic's phones end too (a session belongs to the account, not to a
--   clinic). The audit row records how many sessions ended.
-- The function runs as its owner (the migration role: postgres on Supabase), which may delete rows in the
-- auth schema's tables. The check below stops the push when it may not, instead of failing the owner's
-- first unlink.

do $$
begin
  if to_regclass('auth.sessions') is null or to_regclass('auth.refresh_tokens') is null then
    raise exception '0014 needs the Supabase Auth tables auth.sessions and auth.refresh_tokens';
  end if;
  if not (has_table_privilege('auth.sessions', 'DELETE')
          and has_table_privilege('auth.refresh_tokens', 'DELETE')) then
    raise exception 'role % may not delete from auth.sessions / auth.refresh_tokens (unlink_member ends sessions)',
                    current_user
      using hint = 'Apply the migrations as the postgres role (supabase db push does).';
  end if;
end
$$;

create or replace function app.unlink_member(p_member uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user      uuid := (select auth.uid());
  v_member    record;
  v_sessions  integer;
begin
  if v_user is null then
    raise exception 'sign in to unlink a member' using errcode = 'insufficient_privilege';
  end if;

  select m.id, m.clinic_id, m.user_id
    into v_member
    from public.clinic_members as m
   where m.id = p_member
     for update;

  if v_member.id is null or not app.has_role(v_member.clinic_id, 'ownerDentist') then
    raise exception 'only the clinic owner may unlink member %', p_member
      using errcode = 'insufficient_privilege';
  end if;
  if v_member.user_id is null then
    raise exception 'member % has no account to unlink', p_member using errcode = 'invalid_parameter_value';
  end if;
  if v_member.user_id = v_user then
    raise exception 'you cannot unlink your own account' using errcode = 'invalid_parameter_value';
  end if;

  update public.clinic_members
     set user_id = null
   where id = v_member.id;

  update public.member_invites
     set expires_at = now()
   where member_id = v_member.id
     and claimed_at is null
     and expires_at > now();

  -- Sign the account out everywhere. auth.refresh_tokens.user_id is text in Supabase Auth; tokens tied
  -- to a session also go with it (on delete cascade), the user_id delete catches tokens without one.
  delete from auth.refresh_tokens as t
   where t.user_id = v_member.user_id::text;
  delete from auth.sessions as s
   where s.user_id = v_member.user_id;
  get diagnostics v_sessions = row_count;

  insert into public.audit_events (clinic_id, actor_id, action, entity_type, entity_id, after, device_id)
  values (v_member.clinic_id, v_user, 'statusChange', 'clinic_members', v_member.id::text,
          jsonb_build_object('member_id', v_member.id, 'status', 'unlinked', 'sessions_ended', v_sessions),
          coalesce(nullif(current_setting('app.device_id', true), ''), 'server'));

  return true;
end
$$;

revoke all on function app.unlink_member(uuid) from public, anon;
grant execute on function app.unlink_member(uuid) to authenticated, service_role;
