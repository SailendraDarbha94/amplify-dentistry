-- smoke_app_error_reports.sql
-- Behavioural checks for 0019 (error reports from the phones). Runs after smoke.sql and reuses its
-- fixtures: user 1 owns clinic A (Smile Dental), user 2 owns clinic B.

\set ON_ERROR_STOP on
\set QUIET on

-- Nobody signed in: refused ----------------------------------------------------------------------------
begin;
set local role anon;
do $$
begin
  begin
    perform public.report_app_errors('[]'::jsonb);
    raise exception 'an anonymous caller must not send reports';
  exception when insufficient_privilege then null;
  end;
end
$$;
commit;

-- A signed-in account sends a batch --------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

do $$
declare
  v_batch jsonb := jsonb_build_array(
    -- In shape.
    jsonb_build_object(
      'id', 'eeeeeeee-0000-0000-0000-000000000001', 'kind', 'uncaught', 'errorType', 'StateError',
      'stack', E'PatientFormPage._save (package:ampdent_mobile/features/patients/patient_form_page.dart:187:7)\n<asynchronous suspension>\n_rootRun (dart:async/zone.dart:1399:13)',
      'fingerprint', '0123456789abcdef', 'count', 3,
      'firstAt', '2026-12-20T08:00:00Z', 'lastAt', '2026-12-20T09:30:00Z',
      'appVersion', '0.1.0', 'platform', 'android', 'osVersion', 'Linux 6.1.0 #1 SMP'),
    -- A stack with lines that are not frames: only the frames are kept.
    jsonb_build_object(
      'id', 'eeeeeeee-0000-0000-0000-000000000002', 'kind', 'logged', 'errorType', 'PostgrestException',
      'code', '42501', 'tag', 'billing',
      'stack', E'Exception: could not save Asha +919111111111\n#0 not a kept frame\nPaymentSheet._save (package:ampdent_mobile/features/billing/payment_sheet.dart:212:9)',
      'fingerprint', 'fedcba9876543210', 'count', 1,
      'firstAt', '2026-12-21T08:00:00Z', 'lastAt', '2026-12-21T08:00:00Z',
      'appVersion', '0.1.0', 'platform', 'android', 'osVersion', ''),
    -- Text where a class name belongs: skipped, and it does not stop the rest.
    jsonb_build_object(
      'id', 'eeeeeeee-0000-0000-0000-000000000003', 'kind', 'uncaught',
      'errorType', 'FormatException: Asha, +919111111111',
      'stack', '', 'fingerprint', '1111111111111111', 'count', 1,
      'firstAt', '2026-12-21T08:00:00Z', 'appVersion', '0.1.0', 'platform', 'android'),
    -- Two words where a class name belongs: skipped too.
    jsonb_build_object(
      'id', 'eeeeeeee-0000-0000-0000-000000000008', 'kind', 'uncaught', 'errorType', 'Asha Rao',
      'stack', '', 'fingerprint', '1111111111111111', 'count', 1,
      'firstAt', '2026-12-21T08:00:00Z', 'appVersion', '0.1.0', 'platform', 'android'),
    -- Not a date, not an id, text as a tag, an unknown kind: each skipped.
    jsonb_build_object(
      'id', 'eeeeeeee-0000-0000-0000-000000000004', 'kind', 'uncaught', 'errorType', 'StateError',
      'fingerprint', '2222222222222222', 'firstAt', 'not a date', 'appVersion', '0.1.0', 'platform', 'ios'),
    jsonb_build_object(
      'id', 'not-an-id', 'kind', 'uncaught', 'errorType', 'StateError',
      'fingerprint', '2222222222222222', 'firstAt', '2026-12-21T08:00:00Z', 'appVersion', '0.1.0',
      'platform', 'ios'),
    jsonb_build_object(
      'id', 'eeeeeeee-0000-0000-0000-000000000005', 'kind', 'logged', 'errorType', 'StateError',
      'tag', 'patient Asha', 'fingerprint', '2222222222222222', 'firstAt', '2026-12-21T08:00:00Z',
      'appVersion', '0.1.0', 'platform', 'ios'),
    jsonb_build_object(
      'id', 'eeeeeeee-0000-0000-0000-000000000006', 'kind', 'note', 'errorType', 'StateError',
      'fingerprint', '2222222222222222', 'firstAt', '2026-12-21T08:00:00Z', 'appVersion', '0.1.0',
      'platform', 'ios'),
    -- A report from the future is dated now.
    jsonb_build_object(
      'id', 'eeeeeeee-0000-0000-0000-000000000007', 'kind', 'flutter', 'errorType', 'FlutterError',
      'library', 'widgets library', 'stack', '', 'fingerprint', '0123456789abcdef', 'count', 2,
      'firstAt', '2999-01-01T00:00:00Z', 'appVersion', '0.1.1', 'platform', 'ios'));
  v_stored integer;
  v_seen   integer;
begin
  v_stored := public.report_app_errors(v_batch);
  if v_stored <> 3 then raise exception 'three reports are in shape, % stored', v_stored; end if;

  -- The same batch again (the phone did not get the answer): nothing new.
  v_stored := public.report_app_errors(v_batch);
  if v_stored <> 0 then raise exception 'a batch sent twice must be stored once, % more stored', v_stored; end if;

  -- Not an array, or nothing: nothing stored, nothing raised.
  if public.report_app_errors('{"id": 1}'::jsonb) <> 0 then raise exception 'an object is not a batch'; end if;
  if public.report_app_errors(null) <> 0 then raise exception 'null is not a batch'; end if;

  -- The account that sent them cannot read them, or write the table itself.
  begin
    select count(*) into v_seen from public.app_error_reports;
    raise exception 'a signed-in account must not read reports (saw %)', v_seen;
  exception when insufficient_privilege then null;
  end;
  begin
    select count(*) into v_seen from public.app_error_summary;
    raise exception 'a signed-in account must not read the summary (saw %)', v_seen;
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.app_error_reports (id, kind, error_type, fingerprint, first_seen_at, last_seen_at,
                                          app_version, platform)
    values (gen_random_uuid(), 'uncaught', 'StateError', '0123456789abcdef', now(), now(), '0.1.0', 'ios');
    raise exception 'a signed-in account must not insert reports directly';
  exception when insufficient_privilege then null;
  end;
end
$$;
commit;

-- A class name with type arguments is in shape (checked on a row that is not kept) ------------------------
begin;
set local role service_role;
insert into public.app_error_reports (id, kind, error_type, fingerprint, first_seen_at, last_seen_at,
                                      app_version, platform)
values (gen_random_uuid(), 'uncaught', '_Map<String, List<int?>>', '3333333333333333', now(), now(),
        '0.1.0', 'android');
rollback;

-- What was stored ----------------------------------------------------------------------------------------
begin;
set local role service_role;

do $$
declare
  e public.app_error_reports%rowtype;
  s public.app_error_summary%rowtype;
  v_count integer;
begin
  select count(*) into v_count from public.app_error_reports;
  if v_count <> 3 then raise exception 'expected 3 stored reports, found %', v_count; end if;

  select * into e from public.app_error_reports where id = 'eeeeeeee-0000-0000-0000-000000000001';
  if e.user_id <> '11111111-1111-1111-1111-111111111111' then raise exception 'the sender is the caller'; end if;
  if e.occurrences <> 3 or e.error_type <> 'StateError' or e.platform <> 'android' then
    raise exception 'report 1 not stored as sent';
  end if;
  if e.stack not like 'PatientFormPage._save (%' or e.stack not like E'%\n<asynchronous suspension>\n%' then
    raise exception 'report 1 lost its frames: %', e.stack;
  end if;

  select * into e from public.app_error_reports where id = 'eeeeeeee-0000-0000-0000-000000000002';
  if e.stack <> 'PaymentSheet._save (package:ampdent_mobile/features/billing/payment_sheet.dart:212:9)' then
    raise exception 'only stack frames may be kept, got: %', e.stack;
  end if;
  if e.code <> '42501' or e.tag <> 'billing' then raise exception 'report 2 lost its code or tag'; end if;

  select * into e from public.app_error_reports where id = 'eeeeeeee-0000-0000-0000-000000000007';
  if e.first_seen_at > now() or e.last_seen_at > now() then
    raise exception 'a report must not be dated in the future';
  end if;

  -- No row holds the text that came with the bad reports.
  select count(*) into v_count from public.app_error_reports as r where r::text like '%Asha%' or r::text like '%9111111111%';
  if v_count <> 0 then raise exception '% stored reports hold text that is not from the code', v_count; end if;

  -- The summary: reports 1 and 7 share a fingerprint but not a kind, so they are two lines.
  select count(*) into v_count from public.app_error_summary;
  if v_count <> 3 then raise exception 'expected 3 summary lines, found %', v_count; end if;
  select * into s from public.app_error_summary where fingerprint = '0123456789abcdef' and kind = 'uncaught';
  if s.occurrences <> 3 or s.reports <> 1 or s.accounts <> 1 then raise exception 'summary counts are off'; end if;
  if s.top_frame not like 'PatientFormPage._save (%' then raise exception 'summary top frame: %', s.top_frame; end if;
  if s.clinics <> 'Smile Dental' then raise exception 'summary should name the sender''s clinic, got %', s.clinics; end if;
end
$$;
commit;

-- The daily limit ----------------------------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

do $$
declare
  v_total integer := 0;
  v_batch jsonb;
begin
  -- Six batches of 50 (300 reports) from one account in one day: the limit's worth is stored.
  for b in 0..5 loop
    select jsonb_agg(jsonb_build_object(
             'id', gen_random_uuid(), 'kind', 'uncaught', 'errorType', 'StateError', 'stack', '',
             'fingerprint', lpad(to_hex(b * 50 + i), 16, '0'), 'count', 1,
             'firstAt', now(), 'appVersion', '0.1.0', 'platform', 'android'))
      into v_batch
      from generate_series(1, 50) as i;
    v_total := v_total + public.report_app_errors(v_batch);
  end loop;
  if v_total <> 200 then raise exception 'the daily limit is 200 reports an account, % stored', v_total; end if;

  -- A batch longer than 50 is cut at 50; with the limit reached, nothing more is stored either way.
  if public.report_app_errors(v_batch) <> 0 then raise exception 'nothing may be stored past the limit'; end if;
end
$$;
commit;

-- The other account's limit is its own.
begin;
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
do $$
begin
  if public.report_app_errors(jsonb_build_array(jsonb_build_object(
       'id', gen_random_uuid(), 'kind', 'uncaught', 'errorType', 'StateError', 'stack', '',
       'fingerprint', 'aaaaaaaaaaaaaaaa', 'count', 1, 'firstAt', now(), 'appVersion', '0.1.0',
       'platform', 'android'))) <> 1 then
    raise exception 'one account reaching the limit must not stop another';
  end if;
end
$$;
commit;

select 'smoke app error reports ok' as result;
