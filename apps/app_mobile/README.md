# ampdent_mobile

AmpDent, the dentist's chairside app for Android and iOS. Dental-only clinic
management: patients, appointment book, odontogram and perio chart, findings
and procedures, treatment plan with versioned estimate, consent with e-sign,
clinical notes and photos, prescriptions, GST invoices and ledger,
procedure-triggered recall, lab cases, sterilisation and licence log, export
and audit. Offline-first on a local SQLite store; with a Supabase project
configured the store syncs through `SupabaseSyncEngine` and WhatsApp
messages are queued for the Cloud API worker, otherwise sends open WhatsApp
on the phone through a deep link.

The product and domain rules live in the repo root `CLAUDE.md` and in
`docs/research/` (start with `02-product-spec.md`). This file is only about
running, testing and the layout of this package.

## Run

Everything happens from the repo root first (pub workspace):

```bash
export PATH="/opt/homebrew/bin:$PATH"   # Flutter 3.47 / Dart 3.13
flutter pub get                          # resolves the whole workspace
dart run melos run gen                   # generates packages/data/lib/src/db/app_database.g.dart
```

`app_database.g.dart` is gitignored, so `gen` is mandatory on a fresh clone
before anything in this app compiles.

```bash
cd apps/app_mobile
flutter run -d "iPhone 17"               # any booted simulator / connected device
flutter build ios --simulator --no-codesign
flutter build apk --debug
```

To run against a Supabase project pass the configuration file:

```bash
cp env.example.json env.json          # env.json is gitignored
# fill in SUPABASE_URL and SUPABASE_ANON_KEY (Settings > API of the project)
flutter run -d "iPhone 17" --dart-define-from-file=env.json
```

iOS plugins are resolved with Swift Package Manager (no CocoaPods step).
Android needs the SDK platform the Flutter Gradle plugin asks for; the first
build downloads it.

A fresh install opens the three-step onboarding (clinic, dentist with
registration number, chairs); the app then lands on the Today tab. With the
cloud configured a step 0 comes first: sign in (email and password, or phone
and a one-time code) or continue offline.

## Cloud vs offline

| | `env.json` absent or empty | `env.json` present |
|---|---|---|
| Sync engine | `NoopSyncEngine`; the outbox fills, banner says "Not synced yet - N changes waiting" | `SupabaseSyncEngine` once signed in and the device is linked (with this install's `DeviceInfo` for the `devices` heartbeat after each push); banner shows offline / N waiting / syncing / synced at hh:mm / error (tap to retry) / *N changes need attention* (tap opens the repair screen) / *This account can no longer sync this clinic* (the server refused its writes and lists it as no member, or the link check found it is not one; tap opens the sign-in page) / *3 billing changes are waiting for an owner or receptionist account* (rows the server refused for this account's role, `syncRoleHoldsProvider`; tap opens Settings > Account, which lists each group); `SyncScheduler` runs after writes (5 s debounce), every 5 min and on resume; `CloudLifecycle` asks it to probe reachability (`Reachability`, one request to `/auth/v1/health`) on resume and every 60 s in the foreground, never in the background |
| Sign-in | not offered; Settings > Account says "Cloud not configured" | step 0 of a fresh install (skippable: "Continue offline", remembered in `sync_state`), or later from Settings > Account; "I have an invite code" takes a staff member's code, claimed right after sign-in |
| Clinic link | none | after sign-in `ClinicLinkController` first claims a pending invite code (`claim_member_invite` binds the member row to the account), then applies the `RemoteClinicLinker` rules: local clinic and no server clinic -> push; server clinic and empty phone -> adopt (full pull, onboarding skipped); same clinic on both -> link only, after checking the signed-in account against the link (`lib/core/link_rules.dart`: another member of the clinic takes the phone over, with a `login` audit event; an account that is not a member leaves the sync off and may only sign out or enter an invite code); a never-linked local clinic and an account of another clinic -> chooser (keep local and sign out, or discard local and adopt; refused for a linked clinic); nothing anywhere -> the sign-in page offers *join with an invite code* or *Create a new clinic*, and the router's sign-in gate holds until one is chosen (never a silent second clinic). The device is registered in `public.devices`, primary when `device.primary` names it. Sign-out (`signOutProvider`) first sends what is waiting under the departing account. When a push is refused for an account the server no longer lists as a member (unlinked or deactivated while signed in), the engine reports `SyncState.accessLost` and `syncEngineProvider` runs `ClinicLinkController.recheckMembership`, which lists the memberships and shows the not-a-member card; nothing is held back, the changes wait for an account of the clinic. Billing and clinic setup changes the signed-in account's role may not write wait (`awaitingRole`) and go out once a member whose role may write them signs in on this phone (packages/data/README.md, "Refusals by row-level security") |
| Staff invites | not offered | Settings > Members > *Invite to sign in* (owner, linked phone) calls `create_member_invite` and shows the 8-character code with its 72-hour expiry, copy and share (`share_plus`; the share text carries the code and the `ampdent://app/invite/<code>` link, which opens the app on the sign-in page with the code prefilled through the `/invite/:code` route); *Unlink account* calls `unlink_member` so a member who lost their phone or number can be invited again; the code is never stored on the phone |
| Sync repair | none needed | Settings > Account & sync > *Changes needing attention* (`/settings/account/sync-repair`) lists the rows the server rejected for good and the rows blocked behind them (`SyncRepairService` of the running engine); *Retry* re-queues the chain and syncs, *Discard my change* (confirmed) drops the local change and restores the server's copy where one exists, refused under an account the server no longer lists as a member or whose role may not write the row's table |
| Audit log | all local rows | More > Audit log hides the server's own trigger rows (`device_id = 'server'`) unless *Include server entries* is on |
| WhatsApp | deep link (wa.me) from the phone, logged with `MessageLog.provider = deeplink` | Settings > WhatsApp reads `get_whatsapp_status`; the owner saves the Meta credentials through `set_whatsapp_config` (token to Vault, never stored locally) and can pause sending; while enabled the `CloudQueueMessagingProvider` queues rows (`MessageLog.provider = cloudApi`, `optInReason` = the DPDP rule that allowed the send) for the `whatsapp-send` Edge Function and the patient timeline shows queued / sent / delivered / read / failed |

Everything is testable without a project: `test/cloud/fake_supabase.dart`
fakes GoTrue, PostgREST and the RPCs (WhatsApp and member invites) behind
`package:http`'s `MockClient`, and `AppTestEnv.open(cloudClient: ...)` wires
it in (with the reachability probe stubbed to null; pass `reachability:` to
test it over a `MockClient`). Two fake-clock rules for widget tests that
touch sync: open and close the `AppTestEnv` (and any scratch database) in
`setUp` / `tearDown`, never inside the `testWidgets` body, and read outbox
counts with a query rather than awaiting a drift stream's `.first` (drift's
teardown runs through zero timers that the widget test's fake clock only
fires while frames are pumped; a database opened in the body can stall the
adopt path for good). The founder's step list
for a real project (Mumbai, `ap-south-1`) and a Meta app is
`docs/SETUP-CLOUD.md`. The four
tabs are Today, Patients, Schedule and More; every feature registers its own
routes in `lib/features/<feature>/routes.dart` and `lib/core/router.dart`
spreads them into the `StatefulShellRoute`.

## Test

```bash
cd apps/app_mobile
flutter test                             # widget and unit tests (test/)
flutter test integration_test -d "iPhone 17"   # on-device smoke test
dart run melos run test                  # from the repo root: every package
dart run melos run analyze               # from the repo root: every package
```

Widget tests run on a 360x800 surface with the Ahem test font against an
in-memory database. Two kinds of harness exist:

- `test/helpers/test_env.dart` (`AppTestEnv`) mounts the full app, router
  and shell, exactly as `main.dart` does.
- `test/features/**/*_env.dart` / `feature_harness.dart` mount one feature's
  routes with stubs for their neighbours so a feature's tests compile and
  fail independently of the others.

Run all test files in one `flutter test` invocation: concurrent `flutter
test` processes in this directory race on `build/native_assets`.

`integration_test/smoke_test.dart` boots the real app over an in-memory
database on the simulator and walks onboarding, a new patient, the
odontogram (age-default seeding, a caries finding on 16 MO), a scaling
planned from the catalogue and completed (which raises a hygiene recall), an
invoice issued from the chart and paid in cash, and then asserts the Today
KPI tiles. The flow itself lives in `integration_test/smoke_flow.dart` and
also runs as an ordinary widget test (`test/smoke_flow_test.dart`, 360x800,
Ahem font) on every `flutter test`. It uses polling waits
(`integration_test/smoke_support.dart`), not `pumpAndSettle`, because
indeterminate progress indicators never settle, and it scrolls only as far
as a target needs (realigning widgets to the viewport edge leaves pages
scrolled).

## Code generation

Only `packages/data` uses codegen (Drift). After any table change there:

```bash
dart run melos run gen                   # repo root
# or
cd packages/data && dart run build_runner build
```

The schema version is 1 with no migrations yet; a table change also needs a
`MigrationStrategy.onUpgrade` step in `packages/data/lib/src/db/app_database.dart`.

## Where data lives

Every clinic file lives in one **store folder**, `<application support>/ampdent`
(`Library/Application Support/ampdent` on iOS, `files/ampdent` on Android; `lib/core/app_store.dart`).
Builds before it kept the same files directly in the documents directory; `openAppStore` moves them in
on the first launch and never overwrites. A database with a journal left by a crash is opened where it
is for one launch (SQLite rolls the journal back) and moved on the next; a second database found there
(an older build installed over this one) stays put with its folders. Until they move, iOS flags those
items where they are. Phone backups copy none of it (see [Phone backups](#phone-backups)).

| What | Where | Notes |
|---|---|---|
| Clinic, patients, clinical rows, invoices, audit log, sync outbox | `ampdent.db.sqlite` in the store folder, via `drift_flutter` | opened by `AppDatabase.open(databaseName, directory: appStoreDirectory)` in `main.dart`; SQLite's default rollback journal, so the only other file is a short-lived `ampdent.db.sqlite-journal`; clinical rows are append-only (status transitions, never row deletes) |
| Device id | `sync_state` table (`device_id`), with the clinic setting `device.id` as a legacy fallback | resolved by `bootstrapSession` on launch; the clinic setting syncs between devices, so it is read only on an install that predates `sync_state` and never written |
| Active member | `sync_state` table (`app.active_member_id`) | written on activation and by Settings > Members > *Act as this member* (each records a `login` audit event); `bootstrapSession` falls back to the member the clinic link was made for, then the owner. Older builds kept it in the clinic setting `session.activeMemberId`, which syncs between phones: a phone carries over its own last choice from its audit log, never the setting's value, and never writes the setting |
| Clinic link, pull watermarks, last sync, "continue offline" choice | `sync_state` table | written by `RemoteClinicLinker`, `SupabaseSyncEngine` and `ContinueOfflineNotifier` |
| Supabase session | `supabase_flutter`'s own store: shared preferences, key `flutter.sb-<project ref>-auth-token` (`shared_prefs/FlutterSharedPreferences.xml` on Android, NSUserDefaults on iOS) | only when `env.json` is present; sign-out clears it and keeps every local row; a launch that finds no database deletes it before Supabase starts (`lib/core/orphaned_session.dart`), because iOS backups carry it without the clinic data |
| Meta access token | nowhere on the device | sent once to `set_whatsapp_config`, which stores it in Supabase Vault |
| Clinical photos | `clinics/<clinic>/patients/<patient>/images/` in the store folder, compressed JPEG with EXIF kept | store-relative paths on `ImageRecord` rows; the bytes are not synced, only the rows |
| Consent signatures | PNGs under `clinics/<clinic>/patients/<patient>/signatures/` in the store folder | path and `documentHash` on `ConsentRecord`; the consent PDF is rendered from the PNG on demand and never stored; not synced |
| Licence documents | `licences/` in the store folder | referenced from `Licence` rows; not synced |
| Exports (patient record bundle, clinic export, sterilisation log) | the temporary (cache) directory, then handed to the share sheet | the generated files stay there until the OS clears the cache; phone backups never include it |
| Message log | `message_logs` table | every deep-link send and every Cloud API queue row, never clinical content in a body; the server writes delivery status back through sync |

Tests use `AppDatabase.inMemory()`; nothing touches the file system unless a
test injects a real directory (see `test/features/notes/photo_store_test.dart`).

## Phone backups

The phone's own backups copy no clinic data; on iOS they still carry the sign-in session
(NSUserDefaults) until it moves to the Keychain. Clinic data leaves the phone only through the app's
sync to the clinic's Supabase project in Mumbai (ap-south-1), through files the user exports and
shares, and through the WhatsApp, SMS and UPI links the user opens, which hand the patient's or
guardian's number and the message text (or the payment details) to that app.

| Platform | What copies nothing | How |
|---|---|---|
| Android 12 and later | Google cloud backup; device-to-device transfer (Google's *Copy apps & data*, and phone-clone tools that use Android's transfer) | `android:dataExtractionRules="@xml/data_extraction_rules"`: `<cloud-backup>` and `<device-transfer>` each exclude all nine storage domains |
| Android 7 to 11 | Google cloud backup, device-to-device transfer, `adb backup` | `android:allowBackup="false"`, with `android:fullBackupContent="@xml/backup_rules"` excluding all nine domains in case it is ever switched back on |
| iOS | iCloud Backup and computer (Finder) backups | `BackupExclusion` in `ios/Runner/AppDelegate.swift` marks the store folder excluded from backup on every launch, before the Flutter engine starts |

Why:

- A phone backup goes to the personal Google or Apple account on the phone. That copy sits outside
  the clinic's Supabase project and the audit log, and the clinic cannot have it erased. Standard
  iCloud backups are encrypted with keys Apple holds, and an unencrypted Finder backup keeps app files
  readable.
- Android's cloud backup stops silently once an app passes 25 MB, which a clinic with photos reaches
  quickly, and keeps the last good snapshot. It would look like a safety net without being one.
- A restored or transferred database is a clone. The device id, outbox, numbering counters and audit
  attribution are rows inside it, so two phones running one copy mint the same patient numbers and a
  stale outbox can overwrite newer edits. The planned SQLCipher key will be bound to the phone, so a
  copied database will not open elsewhere anyway.
- App Review Guideline 5.1.3(ii) says apps may not store personal health information in iCloud;
  leaving the data out of iCloud Backup meets the cautious reading of it.

What it means for a clinic:

- **Changing phones with sync on**: let the old phone finish syncing (nothing waiting, nothing needing
  attention), sign in on the new phone, wait for the download, and check the patient list before
  resetting the old phone. The records come down from Supabase. Clinical photos, consent signature
  images, licence scans and the old phone's audit log do not: their bytes are not synced yet, so they
  stay on the old phone (docs/SETUP-CLOUD.md, section 13). If the old phone created the clinic, the new
  one numbers new patients `P-<code>-...`, not `P-00001` (packages/data/README.md, "Numbering").
- **Offline-only**: the phone holds the only copy. A lost, broken or reset phone loses every record,
  and a phone change moves nothing. The exports are copies for reading and for patients' record
  requests, not backups: nothing imports them, and the clinic JSON carries no photos, signatures or
  licence scans. The DCI code requires keeping records for at least three years from the start of
  treatment, so no real clinic should run offline-only until the app has its own backup and restore.
- **An iPhone restored from a backup made after this build ran** opens the app empty and signed out:
  the stored session is dropped because the database did not come back with it.

Limits:

- Exclusion is a request to the operating system, not a guarantee. Apple calls the iOS flag guidance,
  and the phone-clone tools of Samsung, Xiaomi, vivo and OPPO/realme/OnePlus do not document whether
  they honour Android's rules. Encrypting the database with a key that never leaves the phone
  (packages/data/README.md, "Encryption at rest") is what will make an escaped copy useless.
- On iOS the sign-in session still sits in NSUserDefaults, which backups carry; moving it to the
  Keychain (this device only) is a later step.
- Backups made by earlier builds are not deleted. A phone that ran a build before this change with
  Google backup on may hold a copy in Drive until it ages out;
  `adb shell bmgr wipe com.google.android.gms/.backup.BackupTransportService com.amplifydentistry.ampdent_mobile`
  removes it from a connected phone. On iOS, an iCloud or computer backup made before this build first
  ran still holds the database, the files and the session in Documents and NSUserDefaults. Restoring
  it brings the old phone's database back as live data (same device id, outbox and counters), signed
  in while that session can still refresh. If the old phone still runs the app, delete the app on the
  restored phone before opening it, then sign in and adopt the clinic.

Checks: `test/platform/backup_policy_test.dart` (the manifest attributes, with no other source set
overriding or `tools:remove`-ing them; both rule files, only in `main/res/xml`, with their exact section
names, nine excludes and no `<include>`; and, ignoring comments, that `AppDelegate.swift` runs the
exclusion before the engine starts on the same folder and older-build items as `app_store.dart`) and
`test/platform/app_store_test.dart` (the move) run with the other tests; `ios/RunnerTests` checks that
launch ran the exclusion in this process and what it marks
(`xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -destination 'platform=iOS Simulator,name=iPhone 17'`);
`lint { fatal += "DataExtractionRules" }` fails a release build that drops `android:dataExtractionRules`
or `android:fullBackupContent`; lint never checks `android:allowBackup`, so only the policy test catches
it being removed or flipped. On a device,
`adb shell dumpsys package com.amplifydentistry.ampdent_mobile | grep ALLOW_BACKUP` must print nothing.
`adb shell bmgr backupnow com.amplifydentistry.ampdent_mobile`
proves something only when `adb shell bmgr enabled` prints `Backup Manager currently enabled` and the
app has been opened since it was installed or force-stopped; then it must print
`Package com.amplifydentistry.ampdent_mobile with result: Backup is not allowed` (a bare
`Backup finished with result: Backup is not allowed` means backup is off on the phone). On the iOS
Simulator, `xattr -l` on the store folder shows `com.apple.metadata:com_apple_backup_excludeItem`.
None of these replaces a real backup and restore on hardware.

Rules for changes: keep every clinic file under `appStoreDirectory()`; never add an `<include>`, an
empty or misspelt section, or a `<cross-platform-transfer>` section to the rule files; never put
patient data or tokens in shared preferences (supabase_flutter's session is the one exception today,
until it moves to the Keychain).

## Layout

```
lib/main.dart                 database, session bootstrap, ProviderScope, MaterialApp.router
lib/core/                     providers (database, repositories, messaging, fonts, clock),
                              router, shell, session, AppStrings hook, formatting, logging,
                              cloud: config, auth, clinic link, member invites, sync/messaging
                              switch, sync repair providers, WhatsApp RPCs, sync banner,
                              device info, reachability probe, lifecycle hooks
lib/features/<feature>/       routes.dart + pages, providers, models and services per feature
                              (auth: sign-in, account and sync repair; settings: WhatsApp page,
                              member invite sheet; export: audit log with the server toggle)
integration_test/             on-device smoke test
test/                         widget and unit tests (see above); test/cloud/ runs against the fake Supabase
```

Conventions: Riverpod 3 (`Notifier`, `AsyncNotifier`, `Provider`), go_router,
plain immutable Dart classes, strings through `AppStrings`/`MobileStrings`,
`Logger` from `ampdent_core` (no `print`), files under ~400 lines.
