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

The same file names how a clinic reaches you, on the contact page (see
[Contact page](#contact-page)): `SUPPORT_WHATSAPP`, `SUPPORT_EMAIL` and
`SUPPORT_PHONE`, each optional.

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
| Clinic link | none | after sign-in `ClinicLinkController` first claims a pending invite code (`claim_member_invite` binds the member row to the account), then applies the `RemoteClinicLinker` rules: local clinic and no server clinic -> push; server clinic and empty phone -> adopt (full pull, onboarding skipped); same clinic on both -> link only, after checking the signed-in account against the link (`lib/core/link_rules.dart`: another member of the clinic takes the phone over, with a `login` audit event; an account that is not a member leaves the sync off and may only sign out or enter an invite code); a never-linked local clinic and an account of another clinic -> chooser (keep local and sign out, or discard local and adopt, which deletes every local row and the discarded clinic's photos, signatures and licence scans from the store folder: `lib/core/local_store_wipe.dart`; refused for a linked clinic); nothing anywhere -> the sign-in page offers *join with an invite code* or *Create a new clinic*, and the router's sign-in gate holds until one is chosen (never a silent second clinic). The device is registered in `public.devices` through `register_device` (migration 0013) under the signed-in account, so a phone another member takes over moves to that member; it asks for the primary flag when `device.primary` names it, which only the owner's registration sets. Sign-out (`signOutProvider`) first sends what is waiting under the departing account. When a push is refused for an account the server no longer lists as a member (unlinked or deactivated while signed in), the engine reports `SyncState.accessLost` and `syncEngineProvider` runs `ClinicLinkController.recheckMembership`, which lists the memberships and shows the not-a-member card; nothing is held back, the changes wait for an account of the clinic. Billing and clinic setup changes the signed-in account's role may not write wait (`awaitingRole`) and go out once a member whose role may write them signs in on this phone (packages/data/README.md, "Refusals by row-level security") |
| Staff invites | not offered | Settings > Members > *Invite to sign in* (owner, linked phone) calls `create_member_invite` and shows the 8-character code with its 72-hour expiry, copy and share (`share_plus`; the share text carries the code and the `ampdent://app/invite/<code>` link, which opens the app on the sign-in page with the code prefilled through the `/invite/:code` route); *Unlink account* calls `unlink_member` so a member who lost their phone or number can be invited again (the server also signs that account out on every phone); the code is never stored on the phone |
| Sync repair | none needed | Settings > Account & sync > *Changes needing attention* (`/settings/account/sync-repair`) lists the rows the server rejected for good and the rows blocked behind them (`SyncRepairService` of the running engine); *Retry* re-queues the chain and syncs, *Discard my change* (confirmed) drops the local change and restores the server's copy where one exists, refused under an account the server no longer lists as a member or whose role may not write the row's table |
| Audit log | all local rows | More > Audit log hides the server's own trigger rows (`device_id = 'server'`) unless *Include server entries* is on |
| WhatsApp | deep link (wa.me) from the phone, logged with `MessageLog.provider = deeplink` | Settings > WhatsApp reads `get_whatsapp_status`; the owner saves the Meta credentials through `set_whatsapp_config` (token to Vault, never stored locally) and can pause sending; while enabled the `CloudQueueMessagingProvider` queues rows (`MessageLog.provider = cloudApi`, `optInReason` = the DPDP rule that allowed the send) for the `whatsapp-send` Edge Function and the patient timeline shows queued / sent / delivered / read / failed |

Everything is testable without a project: `test/cloud/fake_supabase.dart`
fakes GoTrue, PostgREST and the RPCs (WhatsApp, member invites, error reports) behind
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

**Time limits.** Dart gives up on no request by itself, and on mobile data one can hang without an
error, which used to stop the sync until the app was closed. `CloudHttpClient` (`lib/core/cloud_http.dart`)
ends a request whose whole answer has not come in time: 1 minute for reading a page, 2 for sending
a batch, 30 s for sign-in and tokens, 3 minutes for an Edge Function, none for files. The sync then
tries again on a new connection. Do not use `PostgrestClientOptions.requestTimeout` instead: it does
nothing once the phone waits for the answer.

## Test

```bash
cd apps/app_mobile
flutter test                             # widget and unit tests (test/)
flutter test integration_test -d "iPhone 17"   # on-device smoke test
dart run melos run test                  # from the repo root: every package
dart run melos run analyze               # from the repo root: every package
```

Widget tests run on a 360x800 surface with the Ahem test font against an
in-memory database. The Ahem font draws every letter as a square, so it says
nothing about what fits: `test/small_phone_text_test.dart` loads Roboto and
opens every screen of the Figma export's demo clinic at 360 wide, and fails
when a word is broken over two lines, when the wording of a button, tab,
shortcut tile or form field is cut short, or when a screen overflows. Two
kinds of harness exist:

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
| Device id | `sync_state` table (`device_id`), with the clinic setting `device.id` as a legacy fallback | resolved by `bootstrapSession` on launch; the clinic setting syncs between devices, so it is read only on an install that predates `sync_state` and never written; a launch that finds a copied database mints a new one first (install check, below) |
| Install nonce | `sync_state` table (`install_nonce`) and the device vault (`install-nonce`) | a UUID written to both on a new, upgraded or copied database (`stampInstall`, `lib/core/install_check.dart`); a database whose nonce the vault does not hold is a copy from another phone or install |
| Active member | `sync_state` table (`app.active_member_id`) | written on activation and by Settings > Members > *Act as this member* (each records a `login` audit event); `bootstrapSession` falls back to the member the clinic link was made for, then the owner. Older builds kept it in the clinic setting `session.activeMemberId`, which syncs between phones: a phone carries over its own last choice from its audit log, never the setting's value, and never writes the setting |
| Clinic link, pull watermarks, last sync, "continue offline" choice | `sync_state` table | written by `RemoteClinicLinker`, `SupabaseSyncEngine` and `ContinueOfflineNotifier` |
| Supabase session | the device vault (`lib/core/device_vault.dart`), key `sb-<project ref>-auth-token`, next to the PKCE verifier of a sign-in in progress (`supabase.auth.token-code-verifier`). iOS: Keychain generic passwords, service `com.amplifydentistry.ampdentMobile.device-vault`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synchronizable (`ios/Runner/DeviceVault.swift`). Android: one AES-256-GCM file per key in `no_backup/ampdent-vault/`, sealed by the Keystore key `ampdent-device-vault` (`DeviceVault.kt`) | only when `env.json` is present; `connectCloud` hands `Supabase.initialize` both stores (`deviceAuthOptions`, `lib/core/device_session_storage.dart`); sign-out clears it and keeps every local row. Builds before the vault kept it in shared preferences (`flutter.sb-<project ref>-auth-token`); a launch moves it into the vault and deletes the old keys. A launch that finds no database, or a copied one, deletes it from both places first, with no request to the server (`lib/core/orphaned_session.dart`) |
| App lock | settings in the `sync_state` table (`app.lock`: on or off, fingerprint or face allowed, time away, wrong PINs in a row and when the last one was, by the clock and by the phone's uptime); the PIN's check value in the device vault (`app-lock-pin`) | the PIN itself is stored nowhere: the vault holds a salted PBKDF2-HMAC-SHA256 value (`lib/features/app_lock/pin_code.dart`). Neither syncs, and neither is in a phone backup. A new database removes a check value an earlier install left (`bootstrapAppLock`). See [App lock](#app-lock) |
| Meta access token | nowhere on the device | sent once to `set_whatsapp_config`, which stores it in Supabase Vault |
| Clinical photos | `clinics/<clinic>/patients/<patient>/images/` in the store folder, a JPEG re-encoded without metadata: no EXIF, GPS position, capture time, camera or XMP, the pixels turned upright instead (`compressWithoutMetadata`, `lib/features/notes/photos/photo_store.dart`) | store-relative paths on `ImageRecord` rows, whose `capturedAt` is when the photo was saved; the file is copied to the clinic's storage after a sync (see [Copies of files](#copies-of-files)). When the platform encoder fails, a JPEG or PNG is stored through the metadata filter instead and anything else is refused. Photos stored before this build keep their EXIF: their bytes are hashed on the row, so they are never rewritten |
| Consent signatures | PNGs under `clinics/<clinic>/patients/<patient>/signatures/` in the store folder | path and `documentHash` on `ConsentRecord`; the consent PDF is rendered from the PNG on demand and never stored; copied like photos. The drawing under an accepted plan is `signatures/plan-<plan id>.png` there, its hash on the plan (`acceptedSignatureHash`); plans accepted before this build have the hash only |
| Licence documents | `licences/` in the store folder, as image_picker resized them but without metadata (`writeWithoutMetadata`, `lib/core/image_metadata.dart`; image_picker's resize copies the source's EXIF, GPS included) | referenced from `Licence` rows; copied like photos; anything but a JPEG or PNG is refused |
| Exports and shared files (patient record bundle, clinic export, audit CSV, sterilisation register, Rx, invoice, consent and lab slip PDFs) | a new `ampdent-share/<id>/` folder in the temporary (cache) directory, handed to the share sheet (`lib/core/share_files.dart`) | deleted as soon as the share sheet closes or the share fails; a patient export's images are shared from the store folder and stay there. On Android share_plus first copies every shared file (images too) into `cache/share_plus/` and clears that only at the next share; the launch sweep removes it as well. Phone backups never include the cache |
| Camera and gallery picks (photos, licence scans) | image_picker's copy in the temporary directory: `cache/` on Android, `tmp/` on iOS, with the source's EXIF and GPS | deleted once the photo or scan is in the store folder, retaken or abandoned (`discardTemporaryCopy` in `lib/core/temp_files.dart`); a resized gallery pick on Android leaves its unscaled copy for the launch sweep |
| Error reports waiting to be sent | `diagnostics/error-reports.json` in the store folder (`FileErrorReportStore`, `lib/core/error_reports/error_report_store.dart`) | at most 30 reports of class names, result codes and stack frames, no text from the app's data (see [Error reports](#error-reports)); deleted once sent or after 30 days; like everything in the store folder, in no phone backup |
| Message log | `message_logs` table | every deep-link send and every Cloud API queue row, never clinical content in a body; the server writes delivery status back through sync |

**Temporary copies.** Every launch sweeps what a crash, a killed process or an
older build left in the temporary directories (`sweepTemporaryCopiesAtLaunch`,
`lib/core/temp_sweep.dart`, run from `main.dart` next to the store folder): only
entries directly inside `cache/` (Android) or `Library/Caches` and `tmp/` (iOS),
only under the names this app or a plugin writes (`temporaryCopyRules` lists each
with its writer), never anything in or above the store folder, and only once
nothing has changed for 10 minutes, because an Android share target can still be
reading share_plus's copy after the sheet closed. Rules for changes: hand files to
the share sheet through `shareGeneratedFiles` / `sharePdfBytes` or a staging
folder; never `XFile.fromData` (share_plus leaves `<temp>/<uuid>/<name>`) or
printing's share (`Printing.sharePdf` and `PdfPreview`'s share button leave
`tmp/<name>` on iOS and `cache/share/<name>` on Android); discard every picked
file once stored. `test/platform/temp_copies_policy_test.dart` checks all three.

**Photo metadata.** Photos and licence scans enter the store folder without what
their files say about where, when and with what they were taken. Clinical photos go
through the platform encoder with `keepExif: false`, which writes a fresh JPEG;
everything stored without re-encoding goes through `withoutImageMetadata`
(`lib/core/image_metadata.dart`). That filter keeps a JPEG's frame, tables and scans,
its JFIF header, ICC profile and Adobe colour transform, and of its EXIF only the
orientation; it drops every other APP segment (EXIF with GPS, XMP, IPTC, MPF), comments
and anything after the end of the image (HDR gain maps, motion-photo video). Of a PNG
it keeps the image and display chunks and drops text, XMP, eXIf, tIME and unknown
chunks. Any other format is refused, and the photo page and licence sheet say so.
This replaces the "compression with EXIF retained" of `docs/research/02-product-spec.md`
(decided 2026-11-17, DPDP minimisation): the shooting date in a gallery photo's EXIF
is not kept either. Rules for changes: never `keepExif: true` or
`requestFullMetadata: true`, never `XFile.saveTo` or a byte-for-byte copy into the
store; `test/platform/image_metadata_test.dart` checks these and runs the filter on
real images.

Tests use `AppDatabase.inMemory()`; nothing touches the file system unless a
test injects a real directory (see `test/features/notes/photo_store_test.dart`,
`test/platform/image_metadata_test.dart`, `test/platform/temp_sweep_test.dart` and
`test/platform/local_store_wipe_test.dart`).

## Copies of files

`lib/core/clinic_files/` copies the files behind the rows (consent signatures, licence scans, clinical
photos) from the phone that made them to the clinic's private `clinic-media` bucket, so losing a phone
does not lose them. Rules for changes:

- It runs after each completed pull (`CloudLifecycle`), one file at a time and outside the sync's lock,
  so a slow upload never holds up a record. Signatures go first, then scans, then photos, small ones
  first. A dropped connection ends the run; the next sync goes on where it stopped.
- `ClinicFileIndex` (`ampdent_data`) lists the files from the rows and keeps what was copied in
  `sync_state`. No table changes for it.
- A file is written once and never replaced or deleted, here or there. A stored file that is already
  there counts as copied.
- A path comes from a row, and a row can come from another phone: only `storeRelativePath` decides
  what is read or written, and it lets nothing leave the store's file folders.
- Another phone downloads a file when it is opened, never a whole gallery, and checks it against the
  row's SHA-256 when there is one.
- `PHOTO_BACKUP=false` in `env.json` leaves photos on the phone that took them.

## Phone backups

The phone's own backups copy no clinic data, and no backup or transfer brings the sign-in session to
another phone. Clinic data leaves the phone only through the app's sync to the clinic's Supabase
project in Mumbai (ap-south-1), through files the user exports and shares, and through the WhatsApp
and SMS links the user opens, which hand the patient's or guardian's number and the message text to
that app. The UPI QR on the payment sheet and on an invoice opens no app on this phone: whoever scans
it reads the clinic's UPI id and name, the amount and the invoice number, nothing else.

| Platform | What copies nothing | How |
|---|---|---|
| Android 12 and later | Google cloud backup; device-to-device transfer (Google's *Copy apps & data*, and phone-clone tools that use Android's transfer) | `android:dataExtractionRules="@xml/data_extraction_rules"`: `<cloud-backup>` and `<device-transfer>` each exclude all nine storage domains |
| Android 7 to 11 | Google cloud backup, device-to-device transfer, `adb backup` | `android:allowBackup="false"`, with `android:fullBackupContent="@xml/backup_rules"` excluding all nine domains in case it is ever switched back on |
| iOS | iCloud Backup and computer (Finder) backups | `BackupExclusion` in `ios/Runner/AppDelegate.swift` marks the store folder excluded from backup on every launch, before the Flutter engine starts |
| Both: the sign-in session and the install nonce | iCloud Keychain, a backup restored onto another iPhone, Android backup and transfer, a copied file | the device vault. iOS: Keychain items `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synchronizable, which a backup restores only onto the same iPhone and which background sync can read once the phone has been unlocked after it started (`WhenPasscodeSetThisDeviceOnly` would vanish when the passcode is turned off). Android: files in the no-backup folder, which backup and transfer never include, sealed by a Keystore key that never leaves the phone, so a copied file reads as absent elsewhere |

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
- The session is a credential: a refresh token in a backup signs in as the dentist on any phone.
  Apple's guidance is to keep such data in the Keychain, not in user defaults. The vault is a small
  platform channel of the app's own (about 360 lines of Swift and Kotlin code) rather than
  `flutter_secure_storage`: it adds no dependency, it pins the one protection class and the no-backup
  folder that the tests check, it tells "absent" from "cannot be read right now" (so a locked phone is
  never taken for a copy, where `flutter_secure_storage`'s Android `resetOnError` deletes everything),
  and its storage format changes only when this repo changes it. `flutter_secure_storage` changed its
  Android ciphers in 10.0.0 (December 2025), and its 11.0.0 changelog (August 2026) says data saved
  with the older ones is unusable after upgrading unless 10 ran first; here a lost item means a new
  device id.

What it means for a clinic:

- **Changing phones with sync on**: let the old phone finish syncing (nothing waiting, nothing needing
  attention), sign in on the new phone, wait for the download, and check the patient list before
  resetting the old phone. The records come down from Supabase, and photos, signature images and licence scans when they
  are opened, once the old phone's account page shows *All copied from this phone*. The old phone's audit
  log does not come. If the old phone created the clinic, the new
  one numbers new patients `P-<code>-...`, not `P-00001` (packages/data/README.md, "Numbering").
- **Offline-only**: the phone holds the only copy. A lost, broken or reset phone loses every record,
  and a phone change moves nothing. The exports are copies for reading and for patients' record
  requests, not backups: nothing imports them, and the clinic JSON carries no photos, signatures or
  licence scans. The DCI code requires keeping records for at least three years from the start of
  treatment, so no real clinic should run offline-only until the app has its own backup and restore.
- **An iPhone restored from a backup made after the backup rules shipped** opens the app empty and
  signed out. Restored onto another iPhone, the vault's Keychain items never arrive; restored onto the
  same iPhone, or after deleting and reinstalling the app, they are still there but are deleted at
  launch because the database is not (`lib/core/orphaned_session.dart`).
- **A phone cloned by a tool that ignored the rules** (a database from this build copied onto another
  phone) opens with a new device id and signed out: the copy's install nonce is not in the new phone's
  vault (`lib/core/install_check.dart`). Its outbox still holds whatever the old phone had not sent at
  the moment of the copy, and sync is last-writer-wins, so do not sign in on a clone while the old
  phone is in use; reset it, sign in and adopt the clinic instead.

Limits:

- Exclusion is a request to the operating system, not a guarantee. Apple calls the iOS flag guidance,
  and the phone-clone tools of Samsung, Xiaomi, vivo and OPPO/realme/OnePlus do not document whether
  they honour Android's rules. Encrypting the database with a key that never leaves the phone
  (packages/data/README.md, "Encryption at rest") is what will make an escaped copy useless.
- The vault holds the session and the nonce, not the clinic data: the database file itself is still
  unencrypted (packages/data/README.md, "Encryption at rest").
- Builds before the vault kept the session (access and refresh token, the user's email or phone) in
  shared preferences. iCloud and computer backups made before this build first ran still hold it in
  NSUserDefaults, readable in an unencrypted Finder backup, until the backup is deleted or ages out,
  and the refresh token in it stays usable until that session ends. Restoring such a backup either
  brings the database back as well (a backup from before the backup rules; see below) and the session
  moves into the vault, or it does not and the session is deleted at launch.
- The tripwire catches copies of a database this build has stamped. A database copied before it ran,
  or restored from a backup made before the backup rules, has no nonce yet and is taken for an
  upgrade of this phone's own install. It also cannot see an iPhone restored from its own backup if
  iOS ignored the exclusion flag and restored the database: the Keychain item comes back with it, so
  the nonces match.
- A phone whose vault loses its items is treated as a copy: an Android Keystore that loses or
  invalidates the vault key (rare, but reported on some devices after OS updates), or an iOS
  Keychain reset. It gets a new device id and must sign in again. A new id costs the primary-device role, so
  that phone's new patients take the `P-<code>-00001` form (packages/data/README.md, "Numbering"),
  and `public.devices` shows it as a second device.
- iOS Keychain items outlive the app. Deleting the app leaves the session and nonce on that iPhone
  (never on another one) until the app is reinstalled and opened, which deletes the session, or the
  phone is erased. Android deletes the vault folder and the Keystore key with the app and with
  *Clear storage*, like the database.
- An iPhone that has not been unlocked since it started, or an Android Keystore that cannot be
  reached, makes the vault unavailable. Such a launch keeps cloud sync off (the app works offline and
  loses nothing) and checks again on the next launch, so neither a copied session nor a copied device
  id can reach the server unchecked.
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

Vault checks: `test/platform/session_storage_policy_test.dart` (ignoring comments: the one iOS
protection class, never synchronizable, the no-backup folder and a Keystore key not bound to the lock
screen, the channel name on all three sides, both native registrations and the Xcode target, Supabase
started only with `deviceAuthOptions`, and no shared-preferences session store in `lib/`);
`test/cloud/device_session_storage_test.dart` (the adapters, and the verifier key pinned to what
gotrue writes), `legacy_session_test.dart` (the move, against the real shared-preferences plugin
store), `install_check_test.dart` and `orphaned_session_test.dart` (fresh, upgraded, same and copied
installs, interrupted launches, an unavailable vault) and `test/platform/device_vault_test.dart` (the
channel) run with the other tests. `ios/RunnerTests/DeviceVaultTests.swift` runs the Keychain code
on the Simulator (protection class, in-place update of an older item, the channel handler), and
`android/app/src/test/kotlin/.../DeviceVaultTest.kt` runs the Android vault on the JVM with a software
key in place of the Keystore (`flutter build apk --config-only` writes the Gradle wrapper, then
`./gradlew :app:testDebugUnitTest` and `./gradlew --stop` in `android/`): the file format, copied,
renamed and damaged files, an unreachable or invalidated key. The Keystore itself runs only on a phone: on a debug build,
`adb shell run-as com.amplifydentistry.ampdent_mobile ls no_backup/ampdent-vault` lists one file per
key and `shared_prefs/FlutterSharedPreferences.xml` has no `flutter.sb-` key. On the iOS Simulator,
`plutil -p "$(xcrun simctl get_app_container booted com.amplifydentistry.ampdentMobile data)/Library/Preferences/com.amplifydentistry.ampdentMobile.plist"`
shows no `flutter.sb-` key once a cloud build has launched.

Rules for changes: keep every clinic file under `appStoreDirectory()`; never add an `<include>`, an
empty or misspelt section, or a `<cross-platform-transfer>` section to the rule files; never put
patient data or tokens in shared preferences. Secrets go in the device vault
(`lib/core/device_vault.dart`), and `Supabase.initialize` takes its stores from `deviceAuthOptions`.
Never give a vault item another iOS protection class (`WhenPasscodeSetThisDeviceOnly` items vanish
with the passcode; the classes without `ThisDeviceOnly` move to other phones), never make one
synchronizable, never bind the Android key to the lock screen or user authentication (sync runs
while the phone is locked), and never call `signOut` to drop a session that came with a backup or a
copy (it revokes the session on the phone that still uses it).

## Error reports

When something fails on a clinic's phone, the app tells its maker without anyone
having to call. `main` installs the reporter before anything else
(`installErrorReporting`, `lib/core/error_reports/error_reporting.dart`), and
from then on three things become an `ErrorReport`:

| Kind | What | Caught by |
|---|---|---|
| `flutter` | an error while building, laying out, painting or handling a tap; in a release build part of the screen shows grey | `FlutterError.onError` |
| `uncaught` | an error nobody caught | `PlatformDispatcher.onError` |
| `logged` | an error the app caught, told the user about and logged at error level | the `Logger` sink (`installLogging(onError:)`) |

**What a report holds, and the rule.** A report is made of names from the code
and of numbers: the error's class (`PostgrestException`), a result code where the
class keeps one apart from its message (`42501`, `SQLITE_CONSTRAINT_UNIQUE
patients`, `errno 28`), the stack trace reduced to frames (`function
(package:...dart:line:col)`), a logger tag, the Flutter library, a count, two
times, the app version, the platform and the system's version. **It never holds
text written at run time**: no exception message, no log line, no Flutter error
description, because those can quote what was on the screen or in a row (a name
in a format error, a widget's text in a layout error). Of a log line only the
error class it names is kept (`sign-in failed: AuthApiException`). Every text
field has a shape it must match (`lib/core/error_reports/error_scrub.dart`: a
class name has a space only after a comma, the Flutter library is one of
Flutter's own names), is
checked when a report is built and again when one is read back from the file,
and the server checks the same shapes once more (`supabase/migrations/0019`).
Rules for changes: build reports only through `ErrorReport.build`, never add a
field for free text, and never read an error's `message`, `details` or
`toString()` in `lib/core/error_reports/`. `test/error_reports/` plants a
patient's name, number and note in every kind of error and finds none of it in
what is stored or sent; `test/platform/error_report_policy_test.dart` keeps the
code in that shape.

**How many.** The same error in the same place is one report while it waits; a
repeat raises its count. At most 30 wait, at most 60 new ones are made per
launch, and a report not sent for 30 days is dropped. "No connection" errors the
app caught and logged are not reports (`expectedOfflineErrors`); the same error
caught by nobody is.

**Where they go.** Reports wait in the store folder and are sent to the clinic's
Supabase project through `report_app_errors` under the signed-in account: at
launch, when someone signs in, when the app returns to the foreground and when a
new report is made, at most every 10 minutes after a failed send. Nothing is
sent from a phone that is not signed in or has no `env.json`; its reports wait.
The transport is an interface (`ErrorReportTransport`), so another destination
replaces one class. A debug build reports nothing (`errorReportingEnabled`).
Reading them: `supabase/README.md`, "Error reports".

**Not covered.** A crash below Dart never reaches these handlers: the system
killing the app for memory, a crash inside a native plugin, an app that stops
answering. A build made with `--obfuscate` would report unreadable frames; the
documented build commands do not use it. An error before the store folder is
known is kept in memory and saved once it is; if the process dies first, it is
lost.

## Contact page

More > *Contact us* (`/contact`, `lib/features/support/`) is how a clinic writes
to or calls you. The page is outside the first-run gate, and the sign-in and
onboarding pages carry a help button to it, so a clinic that cannot sign in can
still reach you. It offers what the build names in `env.json`:

| Key | Shown as | Opens |
|---|---|---|
| `SUPPORT_WHATSAPP` | WhatsApp, with the number | a chat with that number (`wa.me`), the app's name, version and system typed in and not sent |
| `SUPPORT_EMAIL` | Email, with the address | a new message in the mail app, same opening |
| `SUPPORT_PHONE` | Call, with the number | the dialler |

Numbers carry their country code (`+91 ...`). A value that is not a number or an
address counts as not set, and a build that names none shows a card saying so
instead of the options. The details are yours to choose and are not in the
repository. The page asks the clinic to leave patient details out of a message,
shows the version, copies the app details (version, system and one line per
waiting error report) for pasting into a message, and says what an error report
holds.

## App lock

Settings > App lock puts a 4-digit PIN, and a fingerprint or face if the dentist allows one, in front
of the app. It is off until someone turns it on, and it belongs to the phone: each phone of a clinic
has its own lock and PIN, nothing about it syncs.

**What it is and is not.** The lock is a cover over the app (`AppLockGate` in `MaterialApp.builder`,
above the navigator), not encryption: the database file is as readable to someone who can read the
phone's storage as it was before. It keeps a person holding an unlocked phone out of the records.

**It needs the phone's own screen lock.** The lock turns on only on a phone that has a screen lock
(`PhoneAuth.hasScreenLock`: a secure keyguard on Android, a passcode on iOS), because that is how a
forgotten PIN is reset, and because on a phone without one anybody could set one and reset the PIN.
Known gap: if the phone's screen lock is removed later, the settings page warns, but the reset still
accepts a screen lock set afterwards. Refusing it would leave a dentist who forgot the PIN with no
way back to records that may exist nowhere else; closing the gap properly needs a Keystore key that
dies with the screen lock, which is native work not done here.

**When it locks.** At every cold start, and when the app comes back after being out of sight for the
chosen time (1, 5 or 15 minutes; 5 by default), and from Lock now on the settings page. Only `hidden` and `paused` count as out of
sight; `inactive` alone is a system dialog over the app (a permission, the fingerprint prompt, the
notification shade). Nothing has to run in the background: the time away is read off when the app comes
back.

**Time.** The lock measures with the time the phone has been on, sleep included (`phone_uptime.dart`,
`clock_gettime` of the system's C library), not with the phone's date and time, which anyone holding
the phone can move. Where the uptime cannot be read it falls back to the date and time; then a clock
set back while away locks. Rule for changes: keep a moment the lock must remember as a `LockMoment`.

**Locking stops nothing.** The app underneath stays mounted: a half-filled form, a draft under
review and a dictation with the microphone on are all still there after the PIN. While locked it is
not drawn, cannot be touched, takes no keyboard focus and is hidden from screen readers. A dictation
therefore carries on while the phone lies on the tray; the dentist sees the draft after unlocking.
(If Android kills the app in the background, an unapproved draft is lost, with or without the lock:
a draft lives in memory only.) A snack bar or a banner of `rootScaffoldMessengerKey` sits under the
gate too and is not drawn over the lock screen.

**Back.** The gate is a `WidgetsBindingObserver` registered before the router, and answers "handled"
to the back button while locked. Flutter's default Android page transition
(`PredictiveBackPageTransitionsBuilder`) lets each page follow the back gesture of Android 14 and
later by itself, without asking any observer, so a page could be popped under the lock screen. Under
the gate Android pages use `FadeForwardsPageTransitionsBuilder` instead: the same transition without
the gesture preview, and the gesture arrives as an ordinary back press. Do not set another Android
page transition below the gate without the test in `app_lock_gate_test.dart` that sends the gesture.

**The PIN.** Four digits; one repeated digit and straight runs (1234, 4321) are refused. The phone
keeps a salted PBKDF2-HMAC-SHA256 check value in the device vault, never the PIN, and no log, audit
entry or setting ever holds a digit of it. A 4-digit PIN has 10,000 values, so the check value alone
does not protect it against someone who can read the vault; the vault does.

**Wrong PINs.** Four are free. After that each wrong PIN earns a wait before the next try: 30 s,
1 min, 5 min, 15 min, then 1 h each time. The count and the moment of the last wrong PIN are stored,
so closing the app does not clear a wait, moving the phone's date and time neither shortens nor
stretches it, and restarting the phone starts it again (the uptime begins at zero). Nothing is ever deleted after wrong PINs: the phone may hold records that have not synced.

**Forgotten PIN.** "Forgot PIN?" on the lock screen asks for the phone's own screen lock (its PIN,
pattern, password, fingerprint or face, through `local_auth`); when that passes, the dentist chooses
a new app PIN. Nothing on the phone is deleted or signed out, so unsynced work is kept, and the
reset is written to the audit log. A phone that has lost its screen lock cannot reset the PIN until
it has one again, and the lock screen says so; the owner chose this over a reset with the clinic
account's password (2026-12-26), which would need the network. The same reset covers a PIN whose check value the vault
no longer holds.

**Fingerprint or face.** Allowed only after the phone has confirmed one on the settings page, and
asked for once per lock; the PIN always works. `local_auth` needs `FlutterFragmentActivity`
(`MainActivity.kt`), the `USE_BIOMETRIC` permission, AppCompat launch and normal themes
(`res/values*/styles.xml`) and `NSFaceIDUsageDescription` in `Info.plist`;
`test/platform/ios_permissions_test.dart` checks the two manifests.

**Audit.** Turning the lock on or off, changing or resetting the PIN and allowing or removing the
fingerprint are `settingsChange` events on the entity `AppLock` with the device id, once the phone
has a clinic. Unlocking is not audited.

Rules for changes: never make the lock a route, never stop or discard anything when it comes on,
never delete data after wrong PINs, never store the PIN or put the check value anywhere but the
device vault, and never let an address or a setting turn the lock off or replace the PIN without the
current PIN or the phone's screen lock. Not done: the recent-apps picture of Android still shows the
last screen (`FLAG_SECURE` would also block screenshots of the app).

Tests: `test/features/app_lock/` (PIN check value against published PBKDF2 vectors, the waits, the
controller against the database and a memory vault, the gate over the real app with a dictation
running, the settings pages). They cannot show the phone's own prompts, `FlutterFragmentActivity` or
real time away: check those on a phone.

## Layout

```
lib/main.dart                 database, session bootstrap, ProviderScope, MaterialApp.router
                              (with the app lock's gate as its builder)
lib/core/                     providers (database, repositories, messaging, fonts, clock),
                              router, shell, session, AppStrings hook, formatting, logging,
                              cloud: config, auth, clinic link, member invites, sync/messaging
                              switch, sync repair providers, WhatsApp RPCs, sync banner,
                              device info, time limits of requests, reachability probe,
                              lifecycle hooks;
                              store folder, device vault (session stores, install
                              check, launch guard); error_reports/ (what a report may
                              hold, the reporter, its file and its transport)
lib/features/<feature>/       routes.dart + pages, providers, models and services per feature
                              (auth: sign-in, account and sync repair; settings: WhatsApp page,
                              member invite sheet; export: audit log with the server toggle;
                              dantai: dictation page, review page, add-on status, the microphone
                              and the Edge Function client; logic in packages/dantai;
                              support: the contact page and the maker's contact details;
                              app_lock: the gate over the navigator, the lock screen, the PIN's
                              check value, the settings pages)
integration_test/             on-device smoke test
test/                         widget and unit tests (see above); test/cloud/ runs against the fake Supabase
```

Conventions: Riverpod 3 (`Notifier`, `AsyncNotifier`, `Provider`), go_router,
plain immutable Dart classes, strings through `AppStrings`/`MobileStrings`,
`Logger` from `ampdent_core` (no `print`), files under ~400 lines.
