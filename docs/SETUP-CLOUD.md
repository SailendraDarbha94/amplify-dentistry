# Connecting AmpDent to the cloud: Supabase (Mumbai) and WhatsApp Cloud API

The founder's runbook, from an empty Supabase account to a clinic whose phones sync and whose WhatsApp
messages are sent by the server. Done in order it is one sitting (about two hours of clicking, plus the
waits for Meta business verification and template approval, which run in the background).

Nothing in the repository contains a credential. Every secret below is named, never valued; each is
entered once into Supabase, Meta, or the app. The design behind each step is in
`docs/research/03-architecture-and-data.md` (Multi-tenancy; Auth and phone OTP; Offline-first sync and
conflict policy; Integrations: WhatsApp) and the server contract in `supabase/README.md`.

## 0. What you will end up with

```
phone A (owner)  ──push/pull (PostgREST, anon key + user JWT)──>  Supabase project, ap-south-1
phone B (staff)  ──push/pull────────────────────────────────────>    Postgres + RLS (0001..0014)
                                                                     pg_cron, every minute
                                                                       -> app.invoke_whatsapp_send()
                                                                       -> Edge Function whatsapp-send ──> graph.facebook.com (Meta Cloud API)
                                                                     Edge Function whatsapp-webhook <── Meta statuses + patient replies
```

Each phone keeps working with no network; its writes queue in `sync_outbox` and drain when the engine
runs (after a write with a 5 s debounce, every 5 minutes, on app resume, or from Settings > Account >
Sync now). WhatsApp messages queued by a phone become `message_logs` rows on the server; the server sends
them and the phones pull the delivery status back.

## 1. Secrets and settings, by name

Keep this table in your password manager. The right-hand column is the only place each value lives.

| Name | What it is | Where it goes |
| --- | --- | --- |
| Supabase database password | chosen at project creation | your password manager; the CLI asks for it on `supabase link` / `db push` |
| `SUPABASE_URL` | `https://<project-ref>.supabase.co` | `apps/app_mobile/env.json` (gitignored) |
| `SUPABASE_ANON_KEY` | the anon / publishable key (Settings > API) | `apps/app_mobile/env.json`; the only key that ships in the app |
| service_role key | the legacy JWT-form secret key (Settings > API) | Vault secret `ampdent_cron_bearer` (step 5); never in the app, never in git |
| `WHATSAPP_APP_SECRET` | Meta App > App settings > Basic > App secret | `supabase secrets set` (step 6) |
| `WHATSAPP_VERIFY_TOKEN` | a random string you invent (32+ chars) | `supabase secrets set` and Meta's webhook form (steps 6, 8.5) |
| `WHATSAPP_SEND_BEARER` | optional random string; only when the project has no legacy JWT keys | `supabase secrets set` and Vault `ampdent_cron_bearer` (step 5, variant) |
| `WHATSAPP_BATCH_SIZE` | optional, default 25 | `supabase secrets set` |
| `SARVAM_API_KEY` | Sarvam dashboard > API keys (dantAI speech recognition) | `supabase secrets set` (step 14); never in the app |
| `ANTHROPIC_API_KEY` | Claude Console > API keys (dantAI drafts) | `supabase secrets set` (step 14); never in the app |
| `app.runtime_config.functions_base_url` | `https://<project-ref>.supabase.co/functions/v1` | SQL, step 5 |
| Meta permanent access token | system-user token with `whatsapp_business_messaging` + `whatsapp_business_management` | typed by the clinic owner into the app (Settings > WhatsApp); stored in Vault as `whatsapp_access_token:<clinic_id>` by the `set_whatsapp_config` RPC; never on the phone |
| Phone number id, WABA id | Meta App > WhatsApp > API setup | typed into the app; stored in `clinic_whatsapp_configs` |
| Clinic verify token | any string 8-128 chars the owner invents | typed into the app; accepted by the webhook GET as an alternative to `WHATSAPP_VERIFY_TOKEN` |

`SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` are injected into every Edge Function
by the platform; you never set those three as function secrets.

## 2. Prerequisites

- Supabase account with billing enabled (the free tier pauses idle projects; a paused project stops the
  WhatsApp cron). Supabase CLI 2.116 or newer (`brew upgrade supabase`), `psql`.
- A Meta Business Manager account for the company. Business verification is required for a production
  WhatsApp number; Meta's test number works before verification (step 8.7).
- Optional, to validate the SQL and the Edge Functions on this Mac before touching the project:
  Homebrew `postgresql@17` and `deno` (`brew install postgresql@17 deno`), then
  `supabase/tests/run_local.sh`. It initdbs a throwaway cluster, applies every migration, runs the
  smoke files and the Deno tests, and prints `ok: 43 public tables, ... migrations + smoke tests passed`
  and `ok: edge function tests passed`. No Docker.
- The app builds: `flutter pub get && dart run melos run gen` at the repo root (see `apps/app_mobile/README.md`).

## 3. Create the project

1. Dashboard > New project. Name `ampdent-prod` (later `ampdent-staging` for a second one).
2. **Region: Mumbai (ap-south-1).** Health data must stay in India (ABDM HDM policy, DPDP). The region
   cannot be changed after creation.
3. Database password: generate a long one; store it (table above).
4. Postgres version 17 (the default; `supabase/config.toml` pins `major_version = 17`).
5. Note the **project ref** (the subdomain of `https://<project-ref>.supabase.co`).
6. Settings > API: copy the anon key now (for `env.json`) and note where the service_role key is (step 5).

## 4. Enable the extensions, then push the schema

Dashboard > Database > Extensions: enable `pg_cron` (schema `pg_catalog`) and `pg_net` (schema
`extensions`). Vault (`supabase_vault`) comes installed on a new project: Integrations > Vault shows
*Installed* and has no enable button; enable it there only if it is missing. Do this before the
push: migration 0009 schedules the cron job only when `pg_cron` already exists, and 0008 adds the
foreign key into `vault.secrets` only when Vault is reachable (otherwise both print a NOTICE and the
fallbacks below apply).

```bash
cd /path/to/amplify-dentistry
supabase login                                  # opens the browser once
supabase link --project-ref <project-ref>       # CLI 2.116 links and pushes through your login; older ones ask for the database password
supabase db push --dry-run                      # lists 0001_schema.sql ... 0023_account_requests.sql
supabase db push
```

Migration 0014 first checks that the role applying it may delete rows from `auth.sessions` and
`auth.refresh_tokens` (`unlink_member` ends the unlinked account's sessions, section 9.3) and stops the
push with `role ... may not delete from auth.sessions / auth.refresh_tokens` when it may not, rather than
letting the owner's first unlink fail. `supabase db push` applies migrations as `postgres`, which is the
role that needs it. If the push stops there, leave 0014 unapplied (everything before it is in place) and
see section 13.

If the CLI insists on 14-digit timestamp prefixes, rename the files in order
(`20261018000001_schema.sql`, ...) without changing their sequence; `supabase db push` records each file
in `supabase_migrations.schema_migrations` and never re-runs it, so later changes are new files, never
edits to applied ones.

Check in the SQL editor:

```sql
select count(*) from pg_tables where schemaname = 'public';                      -- 43
select jobname, schedule, command from cron.job;                                 -- ampdent-whatsapp-send, * * * * *
select extname from pg_extension where extname in ('pg_cron', 'pg_net', 'supabase_vault');  -- three rows
```

If `cron.job` is empty (extensions enabled after the push), run once:

```sql
select cron.schedule('ampdent-whatsapp-send', '* * * * *', 'select app.invoke_whatsapp_send()');
```

The Drift schema on the phone and the SQL schema are kept in step by
`packages/data/test/schema_parity_test.dart` (every Drift table has a server table and vice versa, with
the named exceptions `sync_outbox`, `sync_state`, `perio_site_readings` locally and `profiles`,
`gst_rates`, `devices`, `clinic_whatsapp_configs`, `member_invites`, `clinic_addons`, `dantai_usage`,
`app_error_reports`, `account_requests` on
the server). Run `cd packages/data && flutter test`
after any schema change on either side.

## 5. Settings the cron job reads

The minute job needs the Edge Functions base URL (in `app.runtime_config`) and a bearer token (in Vault).
SQL editor, as `postgres`:

```sql
insert into app.runtime_config (key, value)
values ('functions_base_url', 'https://<project-ref>.supabase.co/functions/v1')
on conflict (key) do update set value = excluded.value;

-- The bearer whatsapp-send accepts: the service_role key in its legacy JWT form (Settings > API >
-- Project API keys). Paste it between the quotes; the row is encrypted by Vault.
select vault.create_secret('<service_role_key>', 'ampdent_cron_bearer', 'bearer for the whatsapp-send cron');
```

Variant for a project that exposes only the new `sb_secret_...` keys (no JWT-form service_role key): the
API gateway's `verify_jwt` cannot validate those, so set `verify_jwt = false` for `whatsapp-send` in
`supabase/config.toml`, invent a long random string, store it as the Vault secret `ampdent_cron_bearer`
**and** set the same string as the function secret `WHATSAPP_SEND_BEARER` (step 6). The function checks
the bearer itself either way (`_shared/supabase.ts`, `isServiceRequest`).

To rotate the bearer later: `select vault.update_secret(id, '<new value>') from vault.secrets where name = 'ampdent_cron_bearer'`.

## 6. Function secrets and deployment

```bash
supabase secrets set WHATSAPP_APP_SECRET='<Meta app secret, step 8.4>'
supabase secrets set WHATSAPP_VERIFY_TOKEN='<random string you invent now, 32+ chars>'
# optional
supabase secrets set WHATSAPP_SEND_BEARER='<same string as the Vault secret; only with verify_jwt=false>'
supabase secrets set WHATSAPP_BATCH_SIZE=25

supabase functions deploy whatsapp-send
supabase functions deploy whatsapp-webhook
```

`supabase/config.toml` carries `verify_jwt = true` for `whatsapp-send` (cron calls it with the bearer)
and `verify_jwt = false` for `whatsapp-webhook` (Meta sends no Supabase JWT; its `X-Hub-Signature-256`
HMAC under `WHATSAPP_APP_SECRET` is the authentication). The two URLs:

- `https://<project-ref>.supabase.co/functions/v1/whatsapp-send` (POST; cron calls it)
- `https://<project-ref>.supabase.co/functions/v1/whatsapp-webhook` (Meta's callback URL)

Manual trigger and logs:

```bash
curl -X POST "https://<project-ref>.supabase.co/functions/v1/whatsapp-send" \
  -H "Authorization: Bearer <service_role_key>"
# -> {"claimed":0,"sent":0,"retried":0,"failed":0,"errors":[]}
supabase functions logs whatsapp-send
supabase functions logs whatsapp-webhook
```

You can deploy the functions before the Meta side exists; `whatsapp-send` simply finds an empty queue.

## 7. Auth: create the accounts

The app signs in with email + password or phone + one-time code; it has **no sign-up screen**. Accounts
are created in the dashboard; a staff member's account is bound to their member row by an invite code
(step 9.3), never by hand.

Dashboard > Authentication:

1. Providers > **Email**: enabled (default). Password minimum 10 characters. Leave *Confirm email* on;
   users you create by hand are confirmed in the next step, so no confirmation mail is needed and the app
   registers no deep-link scheme.
2. Providers > **Phone** (optional now): Supabase's built-in SMS senders are Twilio, MessageBird, Vonage
   and Textlocal. MSG91, the Indian route in the research, goes through the Send SMS Auth Hook
   (Authentication > Hooks > Send SMS > an Edge Function that calls MSG91's OTP API) and needs DLT
   registration (sender header + template, about ₹5,900 all-in). Until that paperwork is done, leave
   Phone off and sign staff in with email, or enable Phone with Twilio for your own testing.
3. Users > **Add user > Create new user**: the owner-dentist's email and a password, tick *Auto Confirm
   User*. Repeat for each staff member who will use their own phone (or let them sign in by phone OTP
   once step 7.2 is done). No UUIDs to copy: the invite code in step 9.3 does the binding.

Settings > API also lists the JWT expiry; the default (1 hour, refreshed automatically by
`supabase_flutter`) is fine.

A dentist you do not know yet can ask for an account on the website instead, and you approve it in the
website's admin panel, which creates the account for you (section 15). Either way the account starts
with no clinic, and the dentist sets the clinic up on the phone (step 9.2).

## 8. Meta side

1. **Business Manager** (business.facebook.com): Business settings > Security centre > Start
   verification. Upload the GST certificate / incorporation document; this gates the production number
   and the messaging tier limits. Days to weeks; everything below works on the test number meanwhile.
2. **Meta App**: developers.facebook.com > My apps > Create app > type *Business* > add the **WhatsApp**
   product. This creates (or lets you pick) a **WhatsApp Business Account (WABA)**. Copy the **WABA id**
   (WhatsApp > API setup).
3. **Phone number**: WhatsApp > API setup > Add phone number. Use a number not registered on consumer
   WhatsApp or the WhatsApp Business app (it is migrated off them). Verify by SMS or voice. Copy the
   **Phone number id** (a long numeric id, not the phone number). Set the display name (the clinic's name)
   and profile (address, category *Medical and health*).
4. **Permanent token and app secret**: Business settings > Users > System users > Add (name
   `ampdent-sender`, role Admin) > Add assets > Apps: your app, *Manage app*; WhatsApp accounts: the
   WABA, *Manage*. Then *Generate new token*: app = yours, expiry *Never*, permissions
   `whatsapp_business_messaging` and `whatsapp_business_management`. Copy it once; the clinic owner types
   it into the app in step 9.4, and it goes straight to Vault. The **App secret** is at App dashboard >
   App settings > Basic > App secret (Show); that one is `WHATSAPP_APP_SECRET` (step 6) and never enters
   the app.
5. **Webhook**: App dashboard > WhatsApp > Configuration > Webhook > Edit. Callback URL =
   `https://<project-ref>.supabase.co/functions/v1/whatsapp-webhook`, Verify token =
   `WHATSAPP_VERIFY_TOKEN`. *Verify and save* (Meta sends a GET; the function echoes `hub.challenge`).
   Under *Webhook fields* subscribe to **messages** (delivery statuses and inbound replies both arrive on
   it).
6. **Templates**: WhatsApp Manager > Account tools > Message templates > Create template, one per entry
   in `supabase/functions/_shared/templates.json` (23 entries; regenerate with
   `cd packages/messaging && dart run tool/export_templates.dart` after a catalogue change, the test
   `template_export_test.dart` fails while the file is stale). For each entry:
   - Name: the entry's `metaName` exactly (`appt_reminder_24h`). A mismatch fails every send with Meta
     error `(#132001)`.
   - Category: the entry's `category`. All are `UTILITY` except `OTP_AUTH`, which is `AUTHENTICATION`
     and uses Meta's fixed OTP layout (pick *One-time passcode*, *Copy code* button, 10-minute expiry;
     skip the body).
   - Language: English (the only language exported today; Hindi and Telugu are a later step).
   - Body: paste the entry's `metaBody` (the `{{1}}`, `{{2}}` form) and give a sample value per variable
     (a fictional patient name, your clinic name, a date, a time). Nothing clinical appears in any body,
     which is what keeps them in *Utility*; `{link}` is an authenticated URL sent as text.
   - Buttons: `APPT_REMINDER_24H` and `APPT_REMINDER_MORNING` carry a *Quick reply* button with text `1`
     (the entry's `buttons`). No URL buttons.
   - Submit. Utility templates are usually approved within minutes to hours; a rejection shows its reason
     in WhatsApp Manager.
7. **Test number**: before verification, WhatsApp > API setup offers a Meta test number and up to five
   recipient numbers; add your own phone. The test number has its own phone number id; the owner swaps
   to the real one later by re-saving in the app (step 9.4).
8. **Billing in INR**: WhatsApp Manager > Account tools > Payment settings: add a payment method with
   **INR** as the currency and the company's GSTIN. Meta bills per delivered template message (utility and
   authentication ₹0.115, marketing ₹0.8631, plus 18% GST; the dated figures are in the research). INR
   billing is mandatory for Indian WABAs since 1 Jan 2026 and non-INR Indian WABAs stop delivering from
   1 Jan 2027. One WABA can serve many clinics' numbers or each clinic can own its WABA; the schema holds
   one `phone_number_id` per clinic either way.

## 9. The phones

### 9.1 Build with the project

```bash
cd apps/app_mobile
cp env.example.json env.json            # env.json is gitignored
# fill in SUPABASE_URL and SUPABASE_ANON_KEY from Settings > API
# and how a clinic reaches you on the contact page: SUPPORT_WHATSAPP, SUPPORT_EMAIL, SUPPORT_PHONE (each optional)
flutter run -d "iPhone 17" --dart-define-from-file=env.json
dart run tool/next_build.dart           # a new build number before every build that goes on a clinic's phone
flutter build apk --release --dart-define-from-file=env.json
flutter build ipa --dart-define-from-file=env.json
```

Without `env.json` the app is fully offline: `NoopSyncEngine`, WhatsApp opened from the phone via wa.me,
and Settings > Account shows "Cloud not configured". Everything else is identical, so the same build
flag is the only switch.

A release build also sends its own error reports to this project (class names, codes and stack frames, no
patient data; `apps/app_mobile/README.md`, "Error reports"). They need migration 0019 on the server and are
read in the SQL editor with `select * from app_error_summary;` (`supabase/README.md`, "Error reports"). Until
0019 is applied the phones keep their reports and try again later.

### 9.2 First phone: the owner

1. Fresh install: step 0 is the sign-in page. Sign in with the owner's email and password (or "Continue
   offline", remembered until the next sign-in).
2. The app checks `clinic_members` for the user. A new user with no server clinic goes through the
   three-step onboarding (clinic, dentist with registration number, chairs) and the link controller
   **pushes the local clinic**: `clinics` (RLS stamps `created_by`) and the owner's `clinic_members` row
   with `user_id` set, the only bootstrap insert the policies allow. Then the outbox drains and the first
   full pull runs.
   A phone set up offline is pushed when someone first signs in on it (Settings > Account > *Sign in*).
   That account becomes the clinic's owner on the server for good, so the app first asks *Create
   <clinic> on the server with <account> as <owner>?* and sends nothing until it is answered: the owner
   says yes; anyone else taps *Sign out instead* (the clinic stays on the phone) and lets the owner sign
   in first. Only the account that has just gone through onboarding while signed in is not asked.
3. The phone registers itself in `public.devices` (`id` = its device id, `platform`, `app_version`,
   the signed-in account, the server's clock as `last_seen_at`, `is_primary` when the clinic's
   `device.primary` setting names it; only the owner's registration sets or clears that flag) through the
   `register_device` RPC (migration `0013_register_device.sql`). The heartbeat after a push, at most every
   15 minutes, refreshes the same row. Settings > Account lists the clinic's devices.
4. Settings > Account shows the link mode (*pushed local*), the sync status, the last push/pull and a
   *Sync now* button. The shell banner shows offline / N waiting / syncing / synced at hh:mm / error (tap
   retries).

### 9.3 Second phone: a staff member (invite code)

A member row made on the owner's phone has **no `user_id`**: the app does not know which auth account
that person will use. The invite code binds the two (migration `0010_member_invites.sql`):

1. Owner phone (signed in and linked): Settings > Members > the member's menu > **Invite to sign in**.
   The app calls the `create_member_invite` RPC (owner only); the sheet shows an 8-character code
   (`ABCD-EFGH`, no 0/O, 1/I or L), its expiry (72 hours) and *Copy* / *Share* (the share text names
   the clinic and the person, carries the code and the app link `ampdent://app/invite/<code>`, nothing
   clinical). Minting again retires the earlier code, so one code per member is ever live. A member
   who already has an account cannot be invited.
2. Staff phone: install, open the app, tap **I have an invite code** on the sign-in page, type the
   code (or open the `ampdent://app/invite/<code>` link from the share text once the app is installed:
   it lands on the sign-in page with the code prefilled; WhatsApp does not turn custom-scheme links into
   taps, so copy it into the phone's browser or Notes, or just type the code), then sign in with their
   own email/password or phone OTP (an account from step 7.3, or any account they own). Right after
   sign-in the app calls `claim_member_invite`, which binds
   `clinic_members.user_id` to that account (the binding is what makes the clinic visible to them under
   RLS), marks the invite claimed, and returns the clinic id; the app then finds exactly one membership
   on an empty phone and **adopts** the clinic (records the clinic and member ids, skips onboarding,
   runs a full pull, registers the device). Spaces, hyphens and lower case in the code are fine.
3. A staff member who signed in first and typed nothing sees *No clinic is linked to this account yet*
   with two choices: enter the invite code, or **Create a new clinic** (only for an owner setting up the
   first phone). The app never sends an account with no membership to onboarding by itself: a second
   clinic cannot be merged later. Expired, used, unknown or mismatched codes are refused with the
   server's message and the code field stays for correction.

Checks in the SQL editor:

```sql
select m.display_name, m.role, m.user_id, i.code is not null as has_live_code, i.expires_at
  from public.clinic_members m
  left join public.member_invites i on i.member_id = m.id and i.claimed_at is null and i.expires_at > now()
 where m.clinic_id = '<clinic uuid>';
select member_id, claimed_by, claimed_at from public.member_invites where clinic_id = '<clinic uuid>';
```

A phone that already holds a different clinic is not merged automatically: the app offers *keep local
and sign out* or *discard local data and adopt*.

Lost phone or new number: on the owner's phone, Settings > Members > the member's menu > **Unlink
account** (confirmed) calls `unlink_member` (migrations `0012_unlink_member.sql` and
`0014_unlink_member_ends_sessions.sql`): `clinic_members.user_id` is cleared, the member's live code is
retired, and every session of that account ends (its rows in `auth.sessions` and `auth.refresh_tokens` are
deleted). The old account stops seeing the clinic at its next request, and no phone signed in with it can
renew its sign-in: each one is signed out when its current access token expires (the project's JWT expiry,
one hour by default) and needs the password or a code to sign in again. Nothing that account recorded is
touched, and *Invite to sign in* works for that member again. For a lost phone, let that hour pass before
the member claims a new code with the same account: a token issued before the unlink would see the clinic
again until it expires. Sessions belong to the account, not to a clinic, so an account that is also a
member of another clinic is signed out of that clinic's phones as well and signs in again there. The
owner's own row cannot be unlinked; the unlink's audit row (`clinic_members` / `statusChange`) records how
many sessions ended.

```sql
select count(*) from auth.sessions where user_id = '<the unlinked account uuid>';  -- 0 after the unlink
```

A replacement phone gets the clinic by signing in and adopting it: phone backups and phone-to-phone
transfer copy no clinic data and no sign-in session (apps/app_mobile/README.md, "Phone backups"), and an
iPhone restored from a backup made after the backup rules shipped opens signed out. (A backup made before
still holds the old phone's database; the README says how to handle one.) What never synced stays on the
old phone: clinical photos, consent signature images, licence scans, its audit log and any change still
waiting to push. Before retiring a working phone, let it sync until nothing is waiting or needs attention.
A replacement for the clinic's first phone numbers new patients `P-<code>-...` (section 11): only the
phone that created the clinic numbers `P-00001`.

A phone can be shared: sign out on it and another member signs in. Sign-out first sends the changes still
waiting under the departing account (up to about 12 seconds, and only while the phone is online). The
next sign-in checks the account against the clinic on the phone before anything syncs: a member of that
clinic takes the phone over (the app acts as that member from then on and records the change in its audit
log, and the phone's row in the device list moves to that member's account; the primary flag stays where
the owner put it), and an account of another clinic, or of none, is told so and can only sign out or enter
an invite code; the phone's clinic is never replaced from there.

Role matters: only `ownerDentist` may mint invites or save WhatsApp settings; billing tables are readable
by owner, receptionist and accountant only (RLS in `0002`).

### 9.4 WhatsApp in the app (owner only)

Settings > WhatsApp: enter Phone number id, WABA id, Display phone, Permanent access token (step 8.4),
Webhook verify token (any string 8-128 chars) > *Save to server*. The app calls the `set_whatsapp_config`
RPC; the token goes to Vault, the row keeps the secret id, and the page then shows *configured, enabled*
with the queue depth and failures in the last 24 h (`get_whatsapp_status`). The owner can pause sending
without re-entering the token; re-saving with a new token rotates the Vault secret in place.

While the status is *enabled*, every send from the app (appointment confirmation, reminder, invoice
link, recall...) is queued for the server (`CloudQueueMessagingProvider`; the row's `provider` column is
`cloud_api` and `opt_in_reason` records the DPDP rule that allowed it) and the patient timeline shows
queued / sent / delivered / read / failed as the pulls bring the statuses back. Otherwise, or while
loading, the message opens in WhatsApp on the phone (`provider = deeplink`) and the server never touches
that row. Rows queued by older builds carried the same facts as `variables._provider` /
`variables._opt_in_reason`; the server trigger still reads those stamps into the columns.

## 10. End-to-end check

1. Owner phone: Settings > WhatsApp saved, status *configured, enabled*.
2. Book an appointment for a test patient whose phone is one of Meta's allowed test recipients and send the
   confirmation. Within a minute the row in `public.message_logs` goes `queued` -> `sent` (with
   `provider_message_id`), then `delivered` and `read` as the webhook reports; the timeline on the phone
   follows on the next pull.
3. Reply `1` on that phone to a reminder: the appointment flips to `confirmed` (audit row
   `device_id = whatsapp-webhook`), and the phones see it on their next pull.
4. Make a change on the staff phone (complete a procedure); the owner phone shows it after its next sync.
5. Watch the pipeline:

```sql
select id, template_code, status, attempts, next_attempt_at, last_error from public.message_logs
 where provider = 'cloud_api' order by created_at desc limit 20;
select * from app.whatsapp_send_queue;                                        -- due rows (empty when idle)
select * from cron.job_run_details order by start_time desc limit 10;
select status_code, content::text from net._http_response order by created desc limit 5;  -- pg_net responses
select id, platform, app_version, last_seen_at, is_primary from public.devices;
```

Common failures: `(#132001)` template name or language not approved under that WABA; `(#131026)` the
recipient is not a WhatsApp user or blocked the number (permanent, the row goes `failed`); `(#190)` token
invalid or revoked, re-enter it in the app; webhook `401 bad signature` means `WHATSAPP_APP_SECRET` is not
the app secret of the app that owns the webhook; `cron.job_run_details` shows runs but `net._http_response`
is empty means `functions_base_url` or the Vault bearer is missing (`app.invoke_whatsapp_send()` prints a
NOTICE). Retries back off 1, 2, 4, ... minutes; the sixth failure is final.

A row the server rejects for good (4xx: RLS, a check constraint, a unique index) is **quarantined** on the
phone with the rows that depend on it **blocked** behind it; everything else keeps syncing. The shell
banner says *N changes need attention* and opens Settings > Account & sync > **Changes needing
attention**, which lists each held row (entity, label, status code, error class, when it was changed)
with *Retry* (re-queues the row and its chain, then syncs) and *Discard my change* (confirmed: the local
change is never sent; where the server holds the row its copy replaces the phone's, otherwise the record
stays on the phone marked as rejected in the audit log). `sync_outbox.status`, `server_status_code` and
`blocked_by` carry the same state for `sqlite3` on the database file. Phone backups do not include it, so
copy it from a debug build:
`adb exec-out run-as com.amplifydentistry.ampdent_mobile cat files/ampdent/ampdent.db.sqlite > ampdent.db.sqlite`.

Reachability: every 60 s in the foreground and on every resume the app asks the scheduler to probe
`<SUPABASE_URL>/auth/v1/health` (one short request, no connectivity plugin); a phone that just got its
network back syncs within the minute, and `devices.last_seen_at` is refreshed by the engine's heartbeat
(platform and app version, at most once per 15 minutes) after each successful push.

The phone's audit log hides the server's own trigger rows (`device_id = 'server'`) by default; More >
Audit log > **Include server entries** shows them.

## 11. How sync reconciles (what to expect between phones)

Per table, in `packages/data/lib/src/sync/sync_tables.dart`:

- **Last writer wins by server `updated_at`** for clinic, members, chairs, settings, catalogue, drugs,
  labs, patients, appointments, visits, treatment plans and lines, procedures, findings, clinical notes,
  image and implant records, estimates, DPDP data consents, invoices, adjustments, recalls, lab cases,
  licences and message logs. A local row with an unpushed edit is never overwritten until it has been
  pushed, so a status transition made chairside (procedure completed, consent withdrawn, note signed)
  reaches the other phones, and the server still refuses row deletes.
- **Append-only** (insert when absent, never overwrite) for the tables the server itself refuses to
  update: tooth states, medical histories, procedure consents, prescriptions, payments, ledger entries,
  sterilisation cycles, audit events, and perio exams (snapshots; the phone rebuilds its
  `perio_site_readings` index for every pulled exam).
- Invoice numbers are minted by the server on first push and replace the phone's `DRAFT-` number on the
  next pull. WhatsApp delivery state is server-owned; a phone can only cancel a still-queued row.
- Patient and sterilisation load numbers: the phone that created the clinic is its primary device (the
  synced `device.primary` setting) and numbers `P-00001` and `SC-00001`; every other phone numbers
  `P-<code>-00001` and `SC-<code>-00001`, where the code is the first four characters of its device id,
  so numbers minted offline on different phones do not collide. A phone that adopts the clinic never
  takes the primary role, and every phone numbers above the highest number it has pulled. If two phones
  still pick the same patient number (they share a device code and both were offline), the server keeps
  the first; the other phone renumbers its patient at its next sync and records why in its audit log.
- Estimate numbers follow the same scheme (`EST-00001` on the primary device, `EST-<code>-00001` on every
  other phone) and are final from the moment the estimate is issued: the phone mints the number, with or
  without a network, and the server keeps it as sent. Each version of an estimate has its own number.
- Who a phone acts as (Settings > Members > a member's menu > *Act as this member*) is kept on that
  phone: switching on one phone never changes another phone's member.
- Each phone pulls only its clinic (RLS and the `clinic_id` filter agree) and pages by
  `(updated_at, id)`; images sync as metadata only.

## 12. Checklist

- [ ] Project in ap-south-1, Postgres 17, database password stored
- [ ] `pg_cron`, `pg_net`, Vault enabled; `supabase db push` clean; 43 public tables; `cron.job` has `ampdent-whatsapp-send`
- [ ] `app.runtime_config.functions_base_url` set; Vault secret `ampdent_cron_bearer` created
- [ ] `WHATSAPP_APP_SECRET`, `WHATSAPP_VERIFY_TOKEN` set; both functions deployed; `curl` to `whatsapp-send` returns the zero report
- [ ] Owner and staff accounts created and auto-confirmed; UUIDs noted
- [ ] Meta: business verification started, WABA, phone number, system-user token, webhook verified,
      `messages` field subscribed, 23 templates approved under their `metaName`, INR payment method
- [ ] `env.json` on the build machine; owner signed in; clinic pushed; device listed
- [ ] Each staff member invited from Settings > Members and signed in with the code; staff phone adopted the clinic
- [ ] Owner saved the WhatsApp settings; test message delivered; reply `1` confirmed an appointment
- [ ] dantAI (optional, step 14): both keys set, both functions deployed, add-on switched on for the clinic, a test dictation drafted
- [ ] Account requests (optional, step 15): 0023 applied, `account-approve` deployed, your admin account in
      `app.platform_admins`, a test request approved from the admin panel and signed in with on a phone

## 13. Not yet built (known gaps you will meet)

- The invite link is a custom scheme (`ampdent://app/invite/<code>`), which WhatsApp and most chat apps
  do not render as a tappable link; the code in the same text is the fallback. A `https://` universal /
  app link (domain, `assetlinks.json`, `apple-app-site-association`) is a later step.
- The server's own audit trigger rows are not pulled at all by default (`SyncTable.skipServerAuthored`);
  the audit toggle only reveals server rows already on the phone (webhook confirmations arrive through
  the appointment row itself).
- WhatsApp templates are English only; inbound replies other than a confirmation are logged and dropped;
  Meta's per-message cost is kept raw in `provider_payload`, not totalled.
- Phone OTP needs an SMS provider on the project (step 7.2); WhatsApp OTP for staff login is a later step.
- Image bytes are not synced (metadata only); Supabase Storage upload is a later step.
- Phone backups copy no clinic data, on purpose (apps/app_mobile/README.md, "Phone backups"), and the
  app has no backup or restore of its own yet. An offline-only clinic's phone therefore holds its only
  copy, and a phone change keeps only what syncs: the records, not the photos, signature images, licence
  scans or the old phone's audit log.
- The Supabase session lives in the device vault: an iOS Keychain item for this device only
  (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synchronizable) or an Android file in the
  no-backup folder sealed by a Keystore key (apps/app_mobile/README.md, "Where data lives"). The first
  launch of this build moves a session out of shared preferences and deletes the old keys. iCloud and
  computer backups made before that still hold the old session in NSUserDefaults until they are
  deleted or age out; a launch that restores one without its database deletes it, but the copy in the
  backup remains, and its refresh token stays usable until that session ends.
- The copied-install check (an install nonce in `sync_state` and in the vault) only knows databases
  stamped by this build. A phone whose vault loses its items (an Android Keystore that drops the key,
  an iOS Keychain reset) is taken for a copy: it gets a new device id, loses the primary-device role
  (its new patients take the `P-<code>-00001` form) and must sign in again; `public.devices` then lists
  it twice. A phone cloned by a tool that ignored the backup rules also gets a new id and is signed
  out, but its outbox still holds what the old phone had not sent, so reset it instead of signing in.
- A launch that cannot reach the vault (an iPhone not unlocked since it started, an Android Keystore
  failure) keeps sync off for that launch and tries again on the next.
- Update every phone of a clinic, and open the creating phone online once, before adding a phone. A phone
  still on an older build takes the primary role at its first new patient when none is recorded, shares
  its *Act as this member* choice with the other phones, and writes its `devices` row directly, which the
  server refuses on a phone another account registered (logged, harmless). A clinic whose second phone
  already took the role under an older build keeps that phone as primary.
- A shared phone keeps what the departing account could not send (offline at sign-out): the next member
  who signs in sends it under their account. If their role may not write those rows (an associate after
  the owner's invoices, for example), the server refuses them and they show under *changes need
  attention*.
- Unlinking a member ends that account's sessions, but an access token issued before the unlink keeps
  working until it expires (one hour by default); while the member is unlinked it sees nothing of the
  clinic. Sessions cannot be ended for one clinic only: an account that belongs to two clinics is signed
  out of both. If `supabase db push` stopped at 0014 (section 4), unlinking does not end sessions at all
  until the migration applies.
- There is no screen to move the primary role: after the creating phone is replaced, the new phone numbers
  patients `P-<code>-...` and loads `SC-<code>-...`.

## 14. dantAI add-on (optional)

dantAI lets a dentist dictate a visit and review a draft of the case file. It needs two outside
services and is charged by use, so it is off until you switch it on for a clinic.

```
phone ── WAV clip (max 30 s) ──> Edge Function dantai-transcribe ──> Sarvam speech-to-text
phone ── transcript + context ─> Edge Function dantai-draft ──────> Claude (JSON schema)
                                   both: app.dantai_gate (caller's JWT), then app.record_dantai_usage
```

Nothing is stored on the server: no audio, transcript or draft. The functions log ids, lengths, token
counts and error codes only. The draft lives on the phone until the dentist approves it.

### 14.1 Keys and deployment

Create an API key in Sarvam's dashboard and one in the Claude Console (https://platform.claude.com).
Then:

```bash
supabase secrets set SARVAM_API_KEY='<Sarvam key>'
supabase secrets set ANTHROPIC_API_KEY='<Claude key>'
supabase functions deploy dantai-transcribe
supabase functions deploy dantai-draft
```

Both functions keep `verify_jwt = true` (config.toml): the app calls them with the dentist's session.

Optional settings, all with defaults:

| Secret | Default | What it changes |
| --- | --- | --- |
| `DANTAI_STT_MODEL` | `saaras:v4` | Sarvam model. Key terms (drug names, dental terms) are sent to `saaras:v4` only. |
| `DANTAI_STT_MODE` | `codemix` | English words in English, Hindi/Telugu words in their own script. `translate` gives English only. |
| `DANTAI_STT_LANGUAGE` | `unknown` | Let Sarvam detect the language, or pin `en-IN`, `hi-IN`, `te-IN`. |
| `DANTAI_MODEL` | `claude-opus-5-5` | The Claude model that writes the draft. This is the main cost lever (step 14.4). |
| `DANTAI_EFFORT` | `low` | Claude's effort level (`low` to `max`). Higher is slower and costs more. |
| `DANTAI_FALLBACKS` | `on` | When Claude's safety classifiers decline a request, the API re-runs it on another model (a beta feature). `off` disables it, which a HIPAA-enabled Claude organisation needs. |

### 14.2 Switch it on for a clinic

There is no self-service switch: you turn the add-on on, per clinic, in the SQL editor.

```sql
insert into public.clinic_addons (clinic_id, addon, note)
values ('<clinic uuid>', 'dantai', 'pilot from 2026-12-01')
on conflict (clinic_id, addon) do update set is_enabled = true;

-- off again (usage stays on record)
update public.clinic_addons set is_enabled = false where clinic_id = '<clinic uuid>' and addon = 'dantai';
```

The clinic id is in `public.clinics`. In the app, Settings > dantAI shows the switch and the month's use.

### 14.3 Who can use it

`app.dantai_gate` lets through an active member of the clinic whose role is owner dentist, associate
dentist or visiting specialist, when the add-on is on. The phone must be signed in and linked to the
clinic (step 9); an offline-only phone shows why dantAI cannot start.

### 14.4 Usage and what it costs you

Every billable call is a row in `public.dantai_usage`: a speech clip (`audio_ms`) or a draft
(`input_tokens`, `output_tokens`, cache tokens, `model`), with the member who made it and a
`session_id` per dictation. The owner sees the clinic's rows, a dentist their own.

```sql
-- this month by dentist (Indian time); the app shows the same through get_dantai_status
select cm.display_name,
       count(distinct u.session_id)                                   as dictations,
       round(sum(u.audio_ms) filter (where u.kind = 'speech') / 60000.0, 1) as speech_minutes,
       count(*) filter (where u.kind = 'draft')                       as drafts,
       sum(u.input_tokens)       as input_tokens,
       sum(u.cache_read_tokens)  as cache_read_tokens,
       sum(u.cache_write_tokens) as cache_write_tokens,
       sum(u.output_tokens)      as output_tokens
from public.dantai_usage u
join public.clinic_members cm on cm.id = u.member_id
where u.clinic_id = '<clinic uuid>'
  and u.created_at >= date_trunc('month', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'
group by cm.display_name;
```

Your own cost is Sarvam's per-minute rate times the speech minutes, plus Claude's per-token rates times
the tokens (cache reads and writes are priced differently from plain input; all four counts are kept).
What you charge the clinic is not in the code: there is no rate table and no invoice for the add-on
yet. Price it from these rows.

### 14.5 First test

Sign in on a linked phone as a dentist, open a patient, tap dantAI, dictate a sentence and tap the
microphone again. You should see the text, then a draft. If you see "not switched on", step 14.2 is
missing; "for the clinic's dentists" means the account's role; "busy" means Sarvam or Claude refused
the call for now. `supabase functions logs dantai-transcribe` and `dantai-draft` show the upstream
status and error code of each failure.

### 14.6 Not yet built

- The speech segmenter's thresholds are untested on real surgery recordings (packages/dantai/README.md).
- Speech that has not become text when the app closes is lost: the audio is never stored. The text
  and the draft are kept on the phone until approved (apps/app_mobile/README.md, "Where data lives").
- The first slice covers an existing patient's note, medical history and prescription. New patients,
  treatment plans and follow-up bookings are not drafted. For the tooth chart only caries, a fracture,
  mobility and a missing tooth are drafted, each only when said for one named tooth.
- A "no" to a history question is recorded only against a "yes" on file; with no history on file it is
  not saved.
- A next visit the dentist dictates ("review after one week", "next Monday", "on the 15th") only opens
  the booking form with that day after approval; the dentist books there. A range ("a week or ten
  days"), a condition ("if it still hurts") or more than one visit is left in the note.
- No per-clinic drug or key-term list is sent to the speech service; the built-in list is used
  (`supabase/functions/_shared/dantai_keyterms.ts`).
- No rate table, spend cap or invoice for the add-on.
- The patient notice and the data-processing terms for sending speech to Sarvam and text to Anthropic
  are yours to settle before a clinic uses this on patients.

## 15. Account requests from the website (optional)

The website (`apps/website`) has a form where a dentist leaves an email address and the clinic's name,
and a private admin panel where you approve or decline each request. Approving creates the sign-in;
it does not create a clinic. The server side is migration 0023 and one Edge Function
(`supabase/README.md`, "Account requests").

```
dentist     ── website form ──────────────> account_requests (waiting)
you         ── admin panel: sign in, read, Decline
you         ── admin panel: Approve ──────> Edge Function account-approve ──> new account, temporary password
you         <── address and temporary password, shown once
you         ── pass both on to the dentist, with the app
dentist     ── signs in on the phone ─────> "Create a new clinic" ──> onboarding (step 9.2)
```

### 15.1 Server

```bash
supabase db push                          # applies 0023_account_requests.sql
supabase functions deploy account-approve
```

The function needs no secret of its own. It keeps `verify_jwt = false` (config.toml): the browser's
preflight request carries no token, and the function asks the database who the caller is before it
does anything.

### 15.2 Make yourself the admin

The panel lets in only accounts listed in `app.platform_admins`. Nothing in the app or the website can
add one; you do it once, in the SQL editor.

1. Dashboard > Authentication > Users > **Add user > Create new user**: an address used for nothing
   else and a long password from your password manager, *Auto Confirm User* ticked. Keep it apart
   from the account you use as a dentist in the app.
2. SQL editor:

```sql
insert into app.platform_admins (user_id, note)
select id, 'founder' from auth.users where email = '<the admin address>';

select u.email, a.added_at from app.platform_admins a join auth.users u on u.id = a.user_id;  -- one row
```

To take the right away again: `delete from app.platform_admins where user_id = '<uuid>';`.

### 15.3 Website

The website reads the project's address, its publishable (or anon) key and your contact address from
Vercel's environment variables when it is built; the steps are in `apps/website/README.md`, "Put it
online". Until they are set the form is not shown and the admin panel says it is not connected.

### 15.4 Approving a request

Open `https://<your domain>/admin`, sign in with the admin account, and the waiting requests are listed
oldest first.

- **Approve** creates the account and shows the address with a temporary password, once. Copy both
  before you close the box: the password is stored nowhere, and the panel cannot show it again.
- Pass them on to the dentist yourself, together with the app. On the phone the dentist signs in, taps
  **Create a new clinic** and goes through onboarding (step 9.2); that phone becomes the clinic's first
  phone. Staff are added from there with invite codes (step 9.3).
- **Decline** marks the request and does nothing else; no mail is sent either way.
- A request marked *has an account* comes from an address that can already sign in. Approving it
  changes nothing and says so; decline it once you have answered the person.

```sql
select email, clinic_name, status, created_at, decided_at from public.account_requests order by created_at desc;
```

### 15.5 Not yet built

- No password reset in the panel, and the app has no "change password" page. A dentist keeps the
  temporary password until one of the two exists. If a password is lost before the first sign-in,
  delete the account (Authentication > Users), let the dentist send the form again and approve the
  new request.
- No mail is sent to anyone: not on a request, not on a decision. You look at the panel.
- No captcha on the form. The server takes at most 30 requests an hour and holds at most 300 waiting
  ones; past either the form says "try again later" until you decline what is junk.
- Approving does not switch dantAI on; that is still step 14.2, per clinic, once the clinic exists.
- Nothing deletes old requests. To remove one at a person's request:
  `delete from public.account_requests where email = '<address>';`.
