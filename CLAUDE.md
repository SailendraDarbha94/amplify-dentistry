# amplify-dentistry

Dental-only clinic management platform. Flutter monorepo (pub workspace + Melos). India first, offline-first, WhatsApp-native, cash/UPI/GST billing, no insurance plumbing in the core. The research that drives every decision lives in `docs/research/` (start with `00-executive-summary.md`; the build order is in `02-product-spec.md`; the data model and stack in `03-architecture-and-data.md`).

## Layout

```
apps/app_mobile/        ampdent_mobile      Flutter app: Android + iOS, the dentist's phone
apps/website/           (no package)        promotional site: one static page, plain HTML and CSS, no build step
packages/core/          ampdent_core        pure Dart domain model (NO Flutter imports)
packages/terminology/   ampdent_terminology seed vocabularies: procedure catalogue, ICD-10 K00-K14, drugs, consent templates, recall rules
packages/chart_engine/  ampdent_chart_engine dart:ui odontogram + perio chart widgets (depends only on core + Flutter)
packages/data/          ampdent_data        Drift/SQLite local store, repositories, audit log, sync interface
packages/documents/     ampdent_documents   PDF generation (pdf/printing): invoice, estimate, Rx, consent, lab slip, record export
packages/ui/            ampdent_ui          theme + shared widgets
packages/messaging/     ampdent_messaging   WhatsApp/SMS templates, opt-in ledger, outbox, provider interfaces
packages/dantai/        ampdent_dantai      dantAI dictation: draft model, speech segmenter, question rules, drug matching, backend interface (pure Dart)
supabase/               SQL migrations, RLS policies, audit triggers (mirror of the Drift schema); Edge Functions (WhatsApp, dantAI)
services/               later: NestJS webhooks (WhatsApp, payments, ABDM), Windows capture bridge
docs/research/          the research corpus; cite it, do not duplicate it
```

Dependency direction: `core` <- `terminology` <- `data`/`documents`/`chart_engine`/`messaging`/`dantai` <- `app_mobile`. Never import a sibling package's `src/` directly; use its barrel file (`package:ampdent_core/ampdent_core.dart`).

## Commands

```bash
flutter pub get                 # at the repo root; resolves the whole workspace
dart run melos run analyze      # analyze every package
dart run melos run test         # test every package with a test/ dir
dart run melos run gen          # build_runner where needed (packages/data)
cd packages/<p> && flutter test # one package
cd apps/app_mobile && flutter run -d "iPhone 17"
apps/app_mobile/tool/figma_export/export.sh --serve  # every screen as Figma layers; see its README
```

Adding a dependency: edit the member `pubspec.yaml`, then run `flutter pub get` from the repo root. Prefer the dependencies already declared; do not add state-management, routing or codegen libraries beyond `flutter_riverpod`, `go_router`, `drift`/`drift_dev`/`build_runner`.

## Non-negotiable domain rules

- **FDI (ISO 3950) is the stored tooth key.** `ToothId` in `ampdent_core` is canonical; Universal and Palmer are display conversions. Never store Universal numbers.
- **Surfaces are canonical faces** (`M D O F L V R W` as `ToothSurface`), rendered as O/I, B/F, L/P by tooth type and arch at display time. Stored as a sorted surface string.
- **Clinical rows are append-only.** Procedures, findings, tooth states, perio measurements, notes, consents, invoices and payments are never hard-deleted; use status transitions and `AuditEvent`. Only `deleted` as a status, never a row delete.
- **Mixed dentition is first-class.** An arch position can hold a primary and a permanent tooth at once, each with its own state and history.
- **Money is `Money` (integer paise).** Never doubles for currency.
- **Every invoice line carries a `GstClass`** (exempt healthcare SAC 999312, cosmetic taxable, goods HSN 9021, standard). Rates come from the clinic's rate history (the `gst.rates` setting, one row per class and effective date); cosmetic defaults to 18% and is configurable to 5% without ITC. Load the rate table only through `loadGstRateTable` or the app's `gstRateTableProvider` (both decode with `gstRateTableFromSetting`) and change it only with `ClinicRepository.setGstRate`. The rate a document charges, and any screen previewing it, comes only from `gstPercentCharged` (`gstPercentChargedOrNull` for display): the `GstRateTable` rate for a clinic with a GSTIN, and 0% on every line for one without (CGST Act s.32(1)), whose documents are receipts that show nothing about GST. Effective dates are Indian dates (in force from 00:00 IST): date a change `indianDateOf(now)`, never by the device's or the UTC date.
- **Registration number on every prescription, certificate and receipt** (DCI Code 3.4.1). Estimates precede treatment and are versioned; one that understates today's GST (`gstRiseSinceEstimate`: the clinic registered for GST after it was issued, or a rate rose) must be re-issued with its reason before acceptance or the first sitting. An issued estimate is the document the patient was given and prints the same each time: its own lines, prices and GST, laid out from the plan frozen on it at issue (`Estimate.planSnapshot`), never from the plan as it is now (`EstimatePdf.printedPlan`); stored estimates are never rewritten or backfilled.
- **Two unrelated consents:** `ConsentRecord` (procedure consent with tooth numbers, risks, signer capacity, signature hash) and `DataConsent` (DPDP purpose-scoped). Never merge them.
- **Guardian required for under-18 patients.** All messaging routes to the guardian.
- **No clinical content in WhatsApp message bodies**: send a notification plus an authenticated link. The pages behind those links are not hosted yet, so while `patientLinksLiveProvider` (`apps/app_mobile/lib/core/patient_links.dart`) is false the app sends the PDF through the share sheet and offers no link message. Never write "AI detects" anywhere.
- **dantAI drafts, the dentist approves.** A dictation becomes a `CaseDraft` held in memory; nothing reaches the clinical tables until the review page is approved, and the approval is audited (`DantaiApprover`). dantAI writes down what was dictated and never proposes a diagnosis, treatment or drug: keep that true in the prompt (`supabase/functions/_shared/dantai_prompt.ts`) and in any code that fills a draft. A prescription is only issued from the prescription page; a dictated line is carried there only when its drug and strength are in the drug list and no recorded allergy matches (`RxProposal`). Questions are shown, never spoken; the safety ones (`requiredQuestions`) are worked out on the phone. Requests carry age, sex and medical-history flags, never a name, phone number, address or patient number (`PatientContext`). What the dentist says about who the patient is (name, age, sex, mobile number) comes back beside the draft (`SpokenIdentity`); name and age are compared on the phone with the open file (`patientMismatch`): a difference warns on the dictation and review pages and must be confirmed before approval, and nothing of it is ever written to the clinical record or the audit entry. A dictation started from the home screen (`/dantai`) has no patient yet: its request carries an empty `PatientContext` and nothing is asked or saved until the dentist has picked the file from the patients the spoken name can mean (`matchPatients`, compared on the phone); the app offers, it never picks, and the dictation then moves to that patient's session (`handOff`, `take`). For someone with no file, the patient form opens filled in from what was said (`newPatientFormFrom`: name, age, sex, mobile number) and the dentist checks, completes and saves it, guardian rule included; dantAI never creates a patient by itself. The Sarvam and Claude keys live only in the Edge Functions' secrets; the server stores no audio, transcript or draft, only the usage meter (`dantai_usage`). The add-on is switched on per clinic by the service role (`clinic_addons`), never by the app.
- **Error reports carry no text written at run time.** A report (`apps/app_mobile/lib/core/error_reports/`) is the error's class name, a result code, stack frames, counts, times, the app version and the system's version; never an exception message, a log line or a Flutter error description, since those can quote a name, a number or a note. Build one only through `ErrorReport.build`, never add a free-text field, and never read an error's `message`, `details` or `toString()` there; every text column of `app_error_reports` (migration 0019) has a check on its shape, and the phone API can neither read nor write the table except through `report_app_errors`. Reports go to the clinic's own Supabase project, to no outside service (the owner's choice); `ErrorReportTransport` is the one place that would change. Contact details on the contact page come from the build's `env.json` (`SUPPORT_*`), never from the repository.
- **Never store card numbers.** Gateway token, last four digits and brand only. Never hold patient money.
- **Numbers minted offline are kept apart by device.** Plain `P-00001` / `SC-00001` / `EST-00001` only on the clinic's primary device (the phone that created it); every other phone uses its device code (`P-<code>-00001`), and drafts always do. Every mint starts above the highest number already in the local rows (`number_floor.dart`); counters never sync and an offline mint never writes `device.primary`. Two phones sharing a device code can still collide: patients are renumbered on the losing phone's next pull, load, estimate and draft numbers are not. A new numbered document follows the same scheme (packages/data/README.md, "Numbering").
- **Offline-first.** Every write must succeed with no network; IDs are client-generated UUID v4 strings; invoice numbers are minted server-side on first sync (local draft numbers are prefixed `DRAFT-`). An estimate's number is minted on the phone when it is issued (`mintEstimateNumber`) and is final: the patient is given the estimate under it, so it is never a `DRAFT-` number and the server never changes it.
- **Phone backups copy no clinic data.** Android sets `allowBackup="false"` with exclude-all `res/xml/data_extraction_rules.xml` (cloud backup and device transfer) and `backup_rules.xml`; iOS flags the store folder `Library/Application Support/ampdent` excluded at launch. Keep every clinic file under `appStoreDirectory()` (`apps/app_mobile/lib/core/app_store.dart`); never add an `<include>` or `<cross-platform-transfer>` rule, and never put patient data or tokens in shared preferences. Secrets go in the device vault (`apps/app_mobile/lib/core/device_vault.dart`: iOS Keychain `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synchronizable; Android Keystore-sealed files in the no-backup folder), which holds the Supabase session (`deviceAuthOptions`), the install nonce of the copied-install check (`install_check.dart`) and the check value of the app lock's PIN; a session that outlived its database or came with a copy is deleted at launch, never `signOut`. Known gap: backups made before the vault build still hold an old session in NSUserDefaults. A new phone gets data only by sign-in and adopt (`apps/app_mobile/README.md`, "Phone backups").
- **The app lock covers the app; it never stops, discards or deletes.** Settings > App lock (off until turned on, per phone, never synced) puts a PIN, and a fingerprint or face if allowed, in front of the app at a cold start and after 1, 5 or 15 minutes out of sight. It is `AppLockGate` in `MaterialApp.builder`, above the navigator, never a route: the app underneath stays mounted, so a half-filled form, a draft under review and a dictation with the microphone on carry on behind it. Wrong PINs earn waits, measured with the phone's uptime because its date and time can be moved, and never delete anything (the phone may hold unsynced records). It turns on only on a phone that has a screen lock of its own, and a forgotten PIN is reset with that screen lock, audited, with nothing deleted or signed out. The PIN is stored nowhere: only its salted check value, in the device vault. Nothing but the current PIN or the phone's screen lock turns the lock off or replaces the PIN. Keep Android page transitions below the gate free of the back-gesture preview (`apps/app_mobile/README.md`, "App lock").

## Code conventions

- Dart 3.13 / Flutter 3.47. `prefer_single_quotes`, `always_declare_return_types`, `prefer_final_locals`. Run `dart format` before finishing.
- Plain immutable Dart classes with `const` constructors, `copyWith`, manual `toJson`/`fromJson`; no freezed, no json_serializable. Drift is the only codegen.
- Riverpod 3 (`Notifier`, `AsyncNotifier`, `Provider`), no riverpod_generator. go_router for navigation; each feature exposes `List<RouteBase> get <feature>Routes` in `lib/features/<feature>/routes.dart`.
- A provider that depends on today's date watches `localDayProvider` or `localMonthProvider` (`apps/app_mobile/lib/core/local_day.dart`); it never keeps a day it read from `clockProvider` when it was first built. The app stays in memory for days, and `LocalDayWatcher` moves the day on at midnight and when the app comes back to the front.
- Repositories are abstract classes in `ampdent_data` (`PatientRepository`, ...) with Drift implementations; the app depends on the abstractions via providers.
- Widgets must work one-handed on a 360x800 phone, offline, with large tap targets (min 48dp); dentist screens assume gloves and a hurry. Text must fit that width: no word broken over two lines, no button, tab or field label cut short (`apps/app_mobile/test/small_phone_text_test.dart` checks every screen). Where room is tight use `WholeWords` or `OneLine` from `ampdent_ui`, which draw a label smaller instead.
- Every package has tests; `chart_engine` has golden tests; `core` has exhaustive notation/conversion tests; `data` has repository tests against an in-memory database.
- Strings shown to users go through `AppStrings` (en, hi, te planned); do not hard-code Hindi/Telugu yet, keep English with a translation hook.
- No `print`; use the `Logger` from `ampdent_core`.
- Keep each file under ~400 lines; split by concern.

## Scope guardrails

In scope now: patients, appointment book, odontogram, findings, procedures, treatment plan with estimate, consent + e-sign, clinical notes + photos, prescriptions, invoice/receipt/ledger with GST, procedure-triggered recall, lab cases, export + audit, sterilisation/licence log, the app's own error reports, a contact page. Local SQLite only; sync and WhatsApp send go through interfaces with local outbox implementations. dantAI (dictation to a draft note, medical history and prescription for an existing patient, or for one the dentist registers on the patient form filled in from the dictation) is a usage-metered add-on and the one feature that needs the network; everything else must keep working without it.

Out of scope: insurance/CDT, ABDM production calls, AI radiograph analysis, patient app, Flutter web front desk, multi-branch, inventory, payroll, video, memberships, marketing broadcasts.
