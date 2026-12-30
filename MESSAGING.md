# Follow-up reminders

The Go server stores one reminder for each patient, channel and follow-up date. Schedule WhatsApp and SMS separately only when the patient has agreed to both. The reminder time is when the server should submit the message. The follow-up date is when the patient should return. Dates use India Standard Time.

## Before enabling delivery

1. Verify the number with the patient. Record each channel's consent separately and retain the original permission as appropriate. Set up a way for patients to withdraw permission. Handle replies and opt-outs in your clinic inbox and update the patient profile promptly. The portal does not process inbound replies. See [Twilio's messaging policy](https://www.twilio.com/en-us/legal/messaging-policy) and [WhatsApp's business messaging policy](https://business.whatsapp.com/policy).
2. Provision a Twilio sender for each channel you intend to use. Confirm the country and sender requirements with your provider. For Indian domestic SMS, check the company, sender and template registration rules before going live. [Twilio's India SMS guide](https://www.twilio.com/en-us/guidelines/in/sms)
3. For WhatsApp, connect an approved sender, create a utility template and get approval. Use one placeholder, `{{1}}`, for the date in `DD/MM/YYYY` format, such as `05/06/2027`. Include your clinic's identity, a contact method and clear opt-out instructions in the approved wording. [Twilio Content Templates](https://www.twilio.com/docs/content/send-templates-created-with-the-content-template-builder)
4. The SMS text uses the wording below. Check that your route supports the indicated opt-out mechanism. For one-way senders, arrange an approved alternative with the provider first. Verify it matches your sender registration and local requirements before enabling SMS. If your provider requires different wording, amend the SMS body in `server/reminders.go` and its test, then rebuild the server.

   > Your follow-up is on 05/06/2027. Reply STOP to unsubscribe.

5. Review the existing queue. **Enabling delivery will submit overdue reminders for the enabled channels if the follow-up date has not passed.** Cancel any test entries and outdated reminders. Use a separate test environment and an authorised test destination when validating live credentials.

## Server configuration

Set these environment variables on the Go process and restart it. Keep credentials in a server-side secret store. Never expose them to the React client, source control, URLs or logs.

| Variable | Value |
| --- | --- |
| `REMINDERS_ENABLED` | Exactly `true` to enable dispatch. Unset by default. |
| `TWILIO_ACCOUNT_SID` | Account SID starting with `AC` |
| `TWILIO_AUTH_TOKEN` | Account auth token |
| `TWILIO_SMS_FROM` | SMS-capable number in E.164 format or registered alphanumeric sender ID |
| `TWILIO_WHATSAPP_FROM` | Registered WhatsApp sender in E.164 format, optionally prefixed with `whatsapp:` |
| `TWILIO_WHATSAPP_CONTENT_SID` | Approved template SID starting with `HX` |

Leave a sender unset to disable that channel. The channel flags on `GET /api/reminders` indicate configuration only. Verify provider acceptance separately. When both channels are disabled, the server stores schedules without contacting Twilio. A running Go server with continuous database and network access is required for automated delivery. Closing the browser is fine. Shutting down the host pauses dispatch.

## Appointment confirmations

Patients always see an on-screen confirmation when self-booking succeeds. Automatic WhatsApp confirmations for staff bookings are disabled by default and configured separately from follow-up reminders.

1. Verify that each patient's WhatsApp permission covers appointment confirmations. Record permission on their profile and review opt-outs before enabling the feature.
2. Configure `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN` and `TWILIO_WHATSAPP_FROM` on the server as described above. Use a separate approved appointment template. Set `TWILIO_APPOINTMENT_CONTENT_SID` to its `HX` identifier. The template receives only the appointment date in `{{1}}` and time in `{{2}}`, for example `05/06/2027` and `3:15 PM IST`. Include the clinic identity, a contact method and opt-out instructions in the template.
3. Set `APPOINTMENT_CONFIRMATIONS_ENABLED=true` and restart the server to enable provider submissions for future staff bookings and reschedules. This switch operates independently of `REMINDERS_ENABLED`. Leave it unset for local testing.

Each saved timed appointment or new time selected by staff gets at most one immediate submission for a linked, active patient with WhatsApp consent. Staff must verify a guest’s identity before linking the guest reservation. Public booking, linking alone, walk-in registration, cancellation and status changes never trigger messages. Turning on the feature does not send earlier confirmations.

The appointment remains booked if messaging fails. The server checks the recipient, consent and appointment version again and records the provider result in the audit log. **Accepted** means the provider acknowledged the request. **Unknown** means the provider may have received it. Check the provider log before contacting the patient again, including after an interrupted save. Confirmations are best effort with no automatic retries or receipt polling.

Run `go test -run TestBookingConfirmClient ./...` from `server` to check formatting, disabled delivery and ambiguous responses with a mock transport.

## Queue and recovery

- The worker checks due reminders every 30 seconds and claims one at a time in PostgreSQL. It verifies consent, archive status and the original phone number before dispatch. A withdrawal cannot recall a request already sent to the provider.
- **Scheduled** can be rescheduled or cancelled. If the follow-up date passes before processing, an active worker marks the reminder failed instead of sending it.
- **Sending** means a worker has claimed the reminder. After an interruption, stale claims become **Unknown** after five minutes with a running worker. Check the provider log before contacting the patient. Never blindly resend an ambiguous submission.
- **Accepted** means Twilio acknowledged the message. The worker checks for receipts for up to two days from the scheduled send time. The status can remain accepted when no receipt arrives. **Delivered** requires a delivery or read receipt. See [Twilio Message states](https://www.twilio.com/docs/messaging/api/message-resource).
- **Failed** can be cancelled or retried with a future send time after correcting the cause. There are no automatic repeat submissions or fallback to a different channel.
- **Cancelled** frees the date and channel for a new reminder. Changing the phone number requires a new reminder and renewed permission.

Run `go test -run Reminder ./...` from `server` to exercise the date boundaries, consent gates, request formatting and receipt handling. The tests use an in-memory HTTP transport and do not send messages.


For the optional queue integration test, initialise a separate disposable PostgreSQL instance bound to `127.0.0.1`. Create the empty database `niva_disposable_reminders`, run `server/schema.sql` there and set a temporary password for `niva_runtime`. Supply `NIVA_DISPOSABLE_REMINDER_TEST_PORT` and `NIVA_DISPOSABLE_REMINDER_TEST_PASSWORD` to the same test command. The test inserts synthetic records, races four workers and checks a mock delivery receipt. It requires an empty owner table and skips by default. Stop and discard the disposable instance after the run.
