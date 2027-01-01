# Niva Dr

A single-clinic, single-account portal. React and TypeScript provide the responsive interface. Go serves the interface and API on one origin. Supabase hosts PostgreSQL. Authentication is handled in Go using a bcrypt hash and database sessions. No Supabase Auth account or frontend database key is used.

## Source folders

| Folder | Contents |
| --- | --- |
| [client](client) | React and TypeScript portal, mobile browser UI and Playwright tests |
| [server](server) | Go API, PostgreSQL [schema](server/schema.sql), [migrations](server/migrations) and local voice transcription |
| [mobile apk](mobile%20apk) | Flutter Android app, tests and [APK build instructions](mobile%20apk/README.md) |

For a new installation, start with [database configuration](#configuration-and-data) and [build and test](#build-and-test). The repository contains source code. Keep credentials, patient records and signing keys outside Git.

### Android installer

From the repository root on Windows, run the following to build a signed release after setting up the [Flutter toolchain](mobile%20apk/README.md).

```powershell
& '.\mobile apk\Build APK.ps1'
```

The script creates `mobile apk/Niva-Clinic.apk`. For the hosted build, the [Dockerfile](Dockerfile) fetches the [signed Android release](https://github.com/mr-kunal-07/Niva-Dr/releases/tag/v1.0.7) from GitHub and verifies its SHA-256 before packaging it. With each mobile update publish the signed APK first, then update the release URL and digest in the Dockerfile. The public installer contains the HTTPS address and requires clinic sign-in. The signed-in portal serves that file through **Profile → Install APK**. Use **Connection** on the Android sign-in screen to choose USB or your clinic’s HTTPS address.

## Combined web service on Render

Create one Docker web service from the repository root on branch `main`. Keep Root Directory blank, Dockerfile Path `./Dockerfile`, Health Check Path `/healthz`. The Go process serves React and the API together on Render's assigned port. Use the generated HTTPS hostname. Leave `PUBLIC_ORIGIN` unset. Only a database with an existing owner can be connected publicly.

Set `DATABASE_URL` as a private environment variable. Use the limited application role, URL-encoded password, Supabase session pooler on port 5432 and `?sslmode=verify-full&sslrootcert=/opt/niva/supabase.crt`. Never commit this URL. The image verifies checksums for the CA, whisper.cpp and its small quantized multilingual and speech detection models. In Clinic mode the service processes recordings in memory. TinyASR runs on the device. Review dictation before saving.

For Android, use the service HTTPS address with the build script's `-ClinicUrl` option. Existing installations can select **Connection** on the login screen. Keep the signing key private and reuse it for app updates.

The free service is for testing. It sleeps when idle. Startup can take a minute and background reminder delivery cannot be guaranteed. Keep outgoing messages off on the hosted service unless a single reliable scheduler has been configured. Review privacy, access, audit and backup requirements before using real patient data.

## Start on the configured Windows PC

1. If the server is already running, open [the portal](http://127.0.0.1:8787). Otherwise double-click **Start Clinic.cmd**, keep its window open, then open the link.
2. The first person on this computer to complete setup becomes the only owner. Use an email ID and a new password of at least 12 characters and at most 72 bytes. Save the password securely. There is no email reset service. After setup the screen changes to sign-in.
3. Choose **Add patient**. Enter name, mobile number and date of birth. The phone field defaults to +91. Check matching phone numbers before registering a family member. You can upload a patient photo from a JPG, PNG or WebP image up to 10 MB. Only a resized JPEG up to 512 pixels per side is saved. Choose **Edit** on the profile to change personal details or replace or remove the photo.
4. On the patient profile, choose **Record visit** to append a dated consultation. You can enter a follow-up date on or after the visit. Select **Schedule a reminder after saving** to open the reminder form with the return date filled in, or schedule separately. Review clinical entries carefully before saving. Expand a visit and use **Edit visit** to correct it. Open **Revision history** to inspect earlier versions. To remove a mistaken entry use **Delete visit**. Confirm the patient and date. Confirmation permanently removes the visit, its payment, earlier versions and all attached reports from the database. Cancel separate reminders under **Follow-ups**. Reminders start off. Use **Manage consent** to record permission for each channel. Changing the phone number clears consent and cancels scheduled reminders. Use **Delete patient** only after checking the patient ID. Previously archived profiles can still be restored or deleted from **Patients → Archived**.
5. Choose **Schedule reminder** on the profile or under **Follow-ups**. Set the return date and a separate send time in IST. Schedule each channel separately. Use **Follow-ups** to check status, reschedule, cancel or retry a confirmed failure. Delivery is disabled by default. See [messaging setup](MESSAGING.md) before enabling it.
6. **Dashboard** compares unique patients seen, visits and paid revenue with the preceding period of equal length, using clinic dates in IST. Choose today, yesterday, a rolling 7 or 30 days, or an inclusive range of up to 366 days. Payments are grouped by visit date. Unrecorded payments and deleted visits are excluded from revenue. The follow-up metric counts distinct active patient and date pairs from latest visits and scheduled reminders. Overdue counts and today's queue are independent of the selected period. The bell opens current work and upcoming reminders.
7. Open **Profile → Clinic details** to set the clinic name and preview, replace or remove the logo. Choose **Save profile** to update the signed-in header. A blank name restores the default heading. Upload a PNG, JPEG or WebP file up to 2 MB and 4096 pixels per side. The server saves a PNG copy up to 384 pixels per side, so keep your original file.
8. Use **Profile → Account access** to change your password. Choose **Profile → Logout** before leaving the device. Stop a foreground server with Ctrl+C. The scheduler stops when the server is off.

## Permanent deletion

On desktop use **Delete patient** on the profile. On mobile open the three-dot menu. Enter the displayed patient ID, including the NV- prefix, to enable the final button. Choose **Keep patient** to cancel.

Confirming permanently removes the patient, photo, all visits and payments, draft, revisions, reports, linked appointments and reminders in one transaction. A shared phone number never links two patients for deletion. Independent guest bookings remain. The audit log retains action metadata and identifiers. Existing backups, downloaded files and previously sent messages are outside this operation. If the app reports that the record changed, reload and review it before trying again.

Deleting one visit keeps the patient and separately scheduled reminders. Finish or discard a draft correction on that visit first. Discarded drafts and deleted templates are also removed from the database.

## Appointments and self-booking

Open **Appointments → Availability**. Set clinic hours, consultation length and any shorter Doctor hours. Defaults are Monday through Saturday, 9 am to 5 pm IST with 15-minute slots. Block dates for holidays. The calendar prevents overlapping bookings and refuses settings that would displace an upcoming appointment. Regular bookings are limited to 365 days ahead. Walk-ins enter the waiting list immediately, outside the timed slot system. Use the patient profile shortcut or register a new patient from the booking dialog.

Appointments are confirmed on screen. Optional outbound WhatsApp confirmation is documented in [messaging setup](MESSAGING.md). Select a calendar row to change status, reschedule or cancel. Completed, cancelled and no-show statuses are final. Saving a consultation and marking an appointment completed are separate actions.

Self-booking is off until enabled in Availability. **Booking link** copies the current URL. Patients can reserve up to 90 days ahead without signing in. These reservations are separate from clinical profiles until staff verify identity and link the record. Replacing or disabling the link invalidates the previous URL. A loopback URL works only on this computer. For external use, deploy behind HTTPS and route the booking page, its static assets and the token-specific booking API separately from private staff routes. Keep booking tokens out of logs. Do not expose the local staff portal publicly.

## Consultation workflow

Each patient has one server-side draft. Wait for **Draft saved** or use **Save & close**. The patient profile offers **Resume draft**. Dictation can continue in another field while transcription runs. The latest text, dates, charges and payment details are saved. Files upload only with the final visit. Choose **Take report photo** to use the camera with a preview and retake option, or **Upload files** to select existing reports. Enter a separate name for each file. The file extension is kept automatically for downloads in visit history. Attach up to three PDF, JPEG or PNG files per submission, 5 MB combined. The camera requires permission on localhost or HTTPS. Existing reports are retained on correction.

**Templates** saves the four clinical text fields as a reusable set. Remove patient-specific content first. Copying previous medicines or choosing a frequent treatment appends text for review. Frequent entries come from at least two active visits. Verify all text before saving. Record partial or full payment by cash, UPI, card or bank transfer. Blank payment means unknown. Correct the visit to change the amount. Changes do not reschedule existing reminders.

Expand a visit for **Print summary** (includes internal notes and payments) or **Prescription PDF** (appears when treatment exists, excludes notes and billing, includes a signature line). Review and sign before sharing. PDFs are rendered in the browser using device fonts.

### Record a conversation

1. Open **Record visit → Record conversation**. Get permission from everyone first. Choose English (IN) or Hindi, keep the device between both speakers and speak one at a time. TinyASR records one mixed microphone for up to 15 minutes per session, with a 32,000-character transcript limit. Keep the screen open. It cannot identify who spoke.
2. Stop and check the text. Put each turn on its own line and add **Doctor:** or **Patient:** to clarify responsibility. Verify names, decimals, negatives and corrections. You can continue recording or paste a transcript.
3. **Generate report** sends the reviewed text to the signed-in Niva server. The default clinic formatter removes common greetings and duplicates and groups English and some Hindi phrases. The screen identifies the selected service. Use **Fill manually** if generation is unavailable.
4. Compare each section of **Consultation report** with the original. Check the patient, allergies, corrections and any previous entries. The report cannot verify speakers or infer a treatment, dose or follow-up date. Confirm your review and apply the fields to the visit draft. Add a follow-up date in the visit form if applicable.
5. Save and select **Download visit report PDF**. This includes the reason for the visit, medicines, advice and follow-up date. It works even without medicine instructions. The separate **Download prescription PDF** and **Share on WhatsApp** actions appear for visits with treatment. WhatsApp shares only the prescription. Verify permission and recipient, and attach the prescription manually if the browser cannot share files. Check and sign before use. Neither patient document includes private notes, payments or the transcript.

### Report services

By default, `NIVA_REPORT_PROVIDER=clinic` keeps the complete transcript on the signed-in Niva server for this request only. It is neither logged nor saved by the formatter. TinyASR audio remains on the device. Only sections you apply enter the autosaved visit. General-purpose Google credentials alone do not enable external processing.

Google's [standard Gemini API terms](https://ai.google.dev/gemini-api/terms) exclude clinical practice. Only deployments covered by a separate agreement explicitly permitting this workflow and data may use the optional Gemini connector for consultations. The server checks `NIVA_REPORT_PROVIDER`, `NIVA_GEMINI_CLINICAL_AGREEMENT` and `GEMINI_API_KEY` at startup. Keep credentials in private server secrets. Never embed credentials in the APK, client bundle, source or logs. The clinical agreement check is an operator attestation, not a verification by Google.

On a covered deployment, each submission requires fresh confirmation before Niva sends the entire reviewed transcript and the numbered source lines to Gemini. Names and identifiers spoken aloud are part of that text. Audio, visit forms, profile and attachments are excluded. The model returns section assignments by line number. Niva checks coverage, source references and medication rules before displaying the editable draft. Uncertain items may stay in private notes. Failed requests preserve the transcript and never automatically switch services.

An optional live integration test uses one fixed fictional dialogue and no database. From `server`, run `go test -count=1 -run '^TestGeminiFictionalReport$' -v .` with `NIVA_GEMINI_FIXTURE_KEY` set only in the isolated test process. Normal tests use simulated provider responses.

## WhatsApp follow-ups

Save the clinic contact under **Profile → Clinic WhatsApp number**. Open **Follow-ups** to see return dates from the latest visits and scheduled reminders. Select **WhatsApp** beside a patient to open their chat. Confirm that you are signed into the clinic WhatsApp account before sending. The configured number is a callback contact. The portal prepares a draft only for patients with WhatsApp consent. Manual chats do not change the status of scheduled reminders.

## Visit dictation

In **Record visit**, select **English (IN)** or **Hindi** and tap the microphone beside a field. Speak after **Listening** appears. Tap Stop when finished or let the 30-second timer end the recording. A preview may change while you speak. Only the final result enters the editable field and its autosaved draft. Check medicine names, doses, units and negations before saving.

- **TinyASR** is the default. It runs on the device using Telegram’s [TinyASR models](https://huggingface.co/TelegramMessenger/TinyASR) and the [TinyASR library](https://github.com/dkaraush/tinyasr). English uses the general English model. The website loads the selected language from the portal and can cache the verified assets. The first download is about 36 MB for English including the engine and voice detector. Android includes both languages in the signed installer. Audio stays on the device during local recognition. No Telegram login or API key is needed.
- **Clinic** sends the clip to the authenticated Go service after Stop. It runs Whisper Tiny on Render or Whisper Small on Windows. **Auto** uses Clinic for language detection. You can record another field while a Clinic request is processing. The device remembers your selection, including an existing Clinic preference.
- When TinyASR fails or produces no text, select **Use Clinic** within one minute to send the recording to Whisper, or **Discard** to clear it. The pending audio is held in memory only. Closing the editor or letting the offer expire clears it. On the web, **Retry TinyASR** reloads the model after a download failure.

Both builds use Node 24 and [prepare-voice.mjs](client/prepare-voice.mjs) to fetch pinned files and check their SHA-256 digests. The prebuild and predev commands run this automatically. For an offline check run `node client/prepare-voice.mjs --offline`. [Third-party notices](client/public/tinyasr/NOTICE.txt) ship with both apps. The web app uses WebAssembly in a dedicated worker and captures mono audio at 16 kHz. If the browser cannot stream audio into the worker, it can decode the recording locally after Stop.

The website requires microphone access on localhost or HTTPS. Typing works without dictation. For a new Windows PC, install uv and Python 3.13, then run `& '.\Setup Voice.ps1'` under the portal's Windows account. Keep `transcribe.py` in the server working directory.

## Configuration and data

For an existing installation, apply pending migrations in numeric order with the migration administrator. From version 008 run `psql -X -1 -v ON_ERROR_STOP=1 -f server/migrations/009_permanent_deletion.sql` and launch the updated server and web build together. Migration 009 creates scoped delete functions. It leaves existing archived patients and previously hidden visits untouched. Confirming a patient deletion includes that patient's previously hidden visits. Fresh installations include all migrations in `server/schema.sql`.

Run the schema once per fresh database. Set `DATABASE_URL` in the server environment to use the scoped `niva_runtime` account. On a previously configured Windows PC, the launcher can instead use `PGHOST` with the existing Windows-protected `%LOCALAPPDATA%\NivaClinic\runtime.cred` and `prod-ca-2021.crt` in the same directory. Set `PGHOST` to your database hostname before starting the launcher.

For a fresh database, obtain your project CA and a verified direct connection using [Supabase's psql guide](https://supabase.com/docs/guides/database/psql). Run `psql -X -v ON_ERROR_STOP=1 -f server/schema.sql` as a migration administrator, then use `\password niva_runtime` in psql to assign a new random runtime password. Keep the schema private. Supply a server-side `DATABASE_URL` with the runtime user, URL-encoded password, verified hostname, `sslmode=verify-full` and `sslrootcert`. Start the Go binary from `server` with the built UI in `../client/dist`, or supply an absolute `WEB_DIST`. Do not expose connection strings to Vite.

## Mobile workflow

At widths up to 770 px the portal uses a five-item bottom bar. **Home** puts today's queue and follow-ups above **Analytics**. Tap a metric for its details. Swipe horizontally in the patient directory, patient profile, follow-ups or calendar to move between views. Buttons provide the same actions. Swipe down on a menu handle to close an action sheet. Forms have an explicit close button.

- **Patients** offers call, WhatsApp and visit shortcuts. When registering a new patient, choose **After registration** to open the profile, record a visit or add a walk-in. A patient profile has Visits, Details, Reports and Payments tabs. Edit, consent and patient deletion actions are in the three-dot menu.
- **Calendar** has a date picker, daily queue, week and month views. The menu contains Availability and the booking link. **Start consultation** moves the appointment to In consultation and opens the visit editor. Mark the appointment Completed in the calendar when finished.
- **Record visit** keeps the save action on screen. Expand sections for tools, follow-up, payment and reports. In **Reports**, take a photo and optionally crop, rotate or enhance it. Review it before attaching. Unedited photos retain their original colours. Mobile report names default to the file name. The three-file and 5 MB combined limit applies per save.
- Open a patient's **Reports** tab for a file list or choose grid view for image thumbnails. Tap a file to preview images or PDF pages, zoom or download. Password-protected PDFs must be downloaded and opened separately.
- **Profile → Install** offers installation or browser-specific home screen instructions when supported. Use HTTPS on the phone. The app needs a connection to the clinic. The service worker only handles the launch page when the network fails and does not save patient pages or files for offline access.

## Remote mobile and desktop access

The local URL only works on this PC. The responsive UI has been tested at phone and desktop widths. No public website has been published.

- Finish the single account setup locally before enabling a proxy. Confirm a second signup cannot be created. Keep the Go listener on loopback.
- Run a managed HTTPS reverse proxy on the same host. Use an approved clinic domain, trusted TLS certificate, and private access policy such as a clinic VPN. Limit access to authorised devices. For Caddy, [the example configuration](Caddyfile.example) assumes a trusted certificate and key available on that host. Substitute your hostname and certificate paths using the environment variables in the example. Validate the configuration before deploying. See the [Caddy proxy reference](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy).
- Set `PUBLIC_ORIGIN` on the Go process to your exact HTTPS origin, such as `https://clinic.example.org` with no trailing slash. Restart Go. This turns on Secure cookies and requires the configured host. Open that HTTPS URL on the authorised phone and desktop. Use the same origin for the UI and API. Avoid logging URLs with patient IDs, search terms, cookies or request bodies.
- For continuous dispatch, run the service on an always-on host. Validate access controls, backup restores, privacy and retention practices, incident handling and messaging arrangements before storing real patient records. This is an initial implementation. It does not provide multi-user permissions, clinical sign-off or a compliance certification.

## Build and test

Node.js 24 and Go 1.27 were used. The build uses Go from `%LOCALAPPDATA%\NivaClinic\sdk\go\bin` when present or from `PATH` otherwise. With the app stopped, run `.\Build.ps1` from PowerShell to install locked web dependencies, build the web app, run Go tests and compile the server. Run the production build with **Start Clinic.cmd**. Vite can also proxy local API requests to port 8787 for development. Use only a dedicated test database for development.

### Disposable test environment

Use PowerShell 7 on a Windows test machine with PostgreSQL 17, a compiled server and the web build. Use a fresh instance name every time. The commands below use synthetic data, a separate database port and a separate web port.

First terminal, from this directory

```powershell
.\test-db.ps1 start -Instance trial01
$env:PORT = '18787'
$env:REMINDERS_ENABLED = 'false'
$env:APPOINTMENT_CONFIRMATIONS_ENABLED = 'false'
$env:PUBLIC_ORIGIN = ''
Set-Location server
.\niva.exe
```

Second terminal, from this directory

```powershell
.\test-db.ps1 env -Instance trial01
Set-Location client
npx playwright install chromium
npm run test:e2e
```

If using a locally installed Chromium, set `PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH` to its executable path instead of downloading it. The browser test expects the isolated app on port 18787. Never point tests at the Supabase database. When finished, stop the QA server with Ctrl+C, return to the project root and run `.\test-db.ps1 stop -Instance trial01`. The test runner preserves stopped clusters in the Windows temporary directory. Test screenshots are ignored by Git. For the concurrent queue test see [MESSAGING.md](MESSAGING.md).
