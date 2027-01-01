# Niva Clinic on Android

The Flutter client uses the same Go API and clinic records as the [React portal](../client/src). Use the same clinic address and doctor account on both devices. The phone needs a connection to the server. The app restores a valid session after a restart. The server checks the session and returns the clinic profile before the dashboard opens.

## Where to find each workflow

| Desktop portal | Android and mobile portal | Flutter implementation |
| --- | --- | --- |
| Sign in and Profile | First-run setup, email and password, clinic name, logo, WhatsApp number, password change and Logout. The login screen also offers a clinic connection editor on Android. | [Account](lib/account.dart), [navigation](lib/main.dart) |
| Dashboard | **Home** has search, a notification panel, walk-ins, today's queue, follow-ups and recent patients. Tap a metric for details. Expand the charts for patient activity and payments. Choose today, yesterday, 7 days, 30 days or a custom period up to 366 days. | [Dashboard](lib/dashboard.dart) |
| Appointments | **Calendar** has day, week and month views, date and status filters, booking, rescheduling, cancellation and walk-ins. Link guest bookings after checking identity. Check in or start a consultation from today's queue. Mark it completed in Calendar after saving the visit. | [Calendar](lib/appointments.dart), [booking](lib/appointment_booking.dart) |
| Availability and public booking | Open the Calendar menu for clinic and doctor hours, slot duration, blocked dates and self-booking. Copy, preview, replace or disable the link. Staff may book up to 365 days ahead. The guest window is 90 days. | [Availability](lib/appointment_availability.dart), [slots](lib/appointment_slots.dart) |
| Patient directory | **Patients** searches by name, phone or ID. Add a patient with a photo, check shared numbers, then open the profile, start a visit or queue a walk-in. The Archived tab restores previously archived profiles. | [Directory](lib/patients.dart), [registration](lib/patient_form.dart) |
| Patient record | **Visits**, **Details**, **Reports** and **Payments** separate history, contact information, balances and files. Call, open WhatsApp or book directly. The action menu offers editing, consent and permanent deletion with ID confirmation and record version checks. | [Patient profile](lib/patient_profile.dart) |
| Consultation | **Record visit** supports draft recovery, corrections and revisions, previous medicines, suggestions, templates, follow-up dates, reminders and payments. Dictate in Indian English or Hindi with TinyASR previews. Clinic mode and Auto language detection let you start another field during server transcription. | [Editor](lib/visits.dart), [dictation](lib/visit_voice.dart), [history](lib/visit_history.dart) |
| Conversation reports | Choose **Record visit → Record conversation**, confirm permission and record a shared microphone with TinyASR. Verify the transcript and the indicated provider, then tap **Generate report**. If Gemini is configured, each request requires separate consent to send the full transcript. Audio stays on the phone. Compare, edit and verify the draft before applying it to the visit. | [Conversation](lib/visit_conversation.dart) |
| Reports and documents | Photograph, retake, crop, rotate, enhance or upload named reports. Each save accepts up to three PDF, JPG or PNG files totaling 5 MB. Drafts exclude attachments, so save the visit to keep them. Download the visit report from a saved visit. The report includes the reason for the visit. A separate prescription is available for visits with treatment. Both PDFs exclude private notes and payments. The internal print summary includes them. | [Scan](lib/visit_scan.dart), [gallery](lib/visit_reports.dart), [documents](lib/visit_history.dart) |
| Follow-ups | **Follow-ups** searches overdue, due today and upcoming returns. Open calls and WhatsApp chats, manage consent and schedule reminders in IST. Expand Reminder history to filter, retry, reschedule or cancel. Deleting a visit leaves separate reminders active. | [Follow-ups](lib/followups.dart), [scheduling](lib/patient_reminder_editor.dart) |

## Platform differences and dependencies

- Android uses the mobile bottom bar, cards and touch controls. The collapsible desktop sidebar and browser installation prompts stay on the web. Android supplies the camera, file chooser, microphone, PDF renderer and print dialog. Their appearance varies by phone.
- Dates display as DD/MM/YYYY. Clinic schedules use IST. Indian mobile numbers default to +91.
- TinyASR runs on the device. On failure you can choose to send the recording to Whisper within one minute. The [clinic server](../README.md) runs Whisper for Clinic mode. Typing remains available in either mode. The phone opens WhatsApp drafts for review. Automatic reminders and booking confirmations require [separate server configuration](../MESSAGING.md). A clinic WhatsApp number alone does not enable delivery.
- Shared booking links open the web portal for guests. A local USB connection works on the connected phone only. Sharing requires a patient-accessible HTTPS address.

## Verification of version 1.0.0 (build 1)

- The desktop and mobile web suite passed all 10 tests against a separate local PostgreSQL test instance. The Flutter suite passed all 40 tests. Dart analysis reported no issues.
- On an Android 15 x86-64 emulator, the debug build signed in, loaded the dashboard, showed calendar, follow-ups and Profile, registered a test patient, booked a slot and displayed a consultation in Android print preview. A virtual camera photo was named, saved with a new visit, reopened and checked against the server records. The microphone prompt, recording and silent-audio response were exercised.
- The signed release passed Android signature verification. A clean install on the emulator showed the new appointment and visit after sign-in, downloaded the previously saved report through Android's file chooser and returned to sign-in on logout. The APK contains ARM64, 32-bit ARM and x86-64 binaries with a minimum API of 24.
- This exercise used synthetic records and a local USB-style connection. It did not test a physical phone, spoken dictation accuracy, a physical printer, live message delivery or a deployed HTTPS service. The existing clinic server and database were left unchanged.

## Test reference

This map compares the React desktop and mobile sources with Flutter. The [web tests](../client/tests) describe the reference workflows. The following Flutter tests use synthetic data and simulated services.

| Test file | Checks |
| --- | --- |
| [Sign-in and Profile](test/widget_test.dart) | Clinic address validation, offline recovery, session expiry, setup, logout, date and currency formats |
| [Dashboard](test/dashboard_widget_test.dart) | Queue and notification totals, chart drill-downs, date bounds, empty state and search |
| [Appointments](test/appointment_widget_test.dart) | Calendar navigation, status changes, walk-ins, cancellation, rescheduling, availability and guest booking |
| [Patients](test/patient_test.dart) | Registration, consent changes, payments, deletion safeguards, paginated follow-ups, scheduling and IST conversion |
| [Visits](test/visit_test.dart) | Draft conflicts, corrections, overlapping dictation, keyboard layouts, camera review, reports, prescription content and print actions |

Run a suite from this folder with `flutter test test/patient_test.dart`, substituting the file you need. Widget tests cannot establish microphone quality, camera compatibility, physical printing or provider delivery. Check those on the target device with a test account and approved test recipients.
