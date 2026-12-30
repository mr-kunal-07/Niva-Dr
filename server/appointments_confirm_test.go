package main

import (
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

func bookingTestEnv(t *testing.T) {
	t.Helper()
	t.Setenv("REMINDERS_ENABLED", "true")
	t.Setenv("TWILIO_ACCOUNT_SID", mockAccount)
	t.Setenv("TWILIO_AUTH_TOKEN", "sample")
	t.Setenv("TWILIO_WHATSAPP_FROM", mockSender)
	t.Setenv("TWILIO_WHATSAPP_CONTENT_SID", mockTemplate)
	t.Setenv("TWILIO_APPOINTMENT_CONTENT_SID", mockBookingTemplate)
	t.Setenv("APPOINTMENT_CONFIRMATIONS_ENABLED", "true")
}

func TestBookingConfirmClient(t *testing.T) {
	bookingTestEnv(t)
	start := time.Date(2028, 2, 29, 19, 12, 0, 0, time.UTC)
	c := newAppointmentClient()
	calls := 0
	c.client.Transport = mockTwilio(func(r *http.Request) (*http.Response, error) {
		calls++
		if r.Method != "POST" || r.URL.Host != "api.twilio.com" || r.ParseForm() != nil {
			t.Fatal("request")
		}
		if r.Form.Get("ContentVariables") != `{"1":"01/03/2028","2":"12:42 AM IST"}` || r.Form.Get("ContentSid") != mockBookingTemplate || r.Form.Get("To") != "whatsapp:"+mockRecipient || len(r.Form) != 5 {
			t.Fatal("unexpected fields", r.Form)
		}
		return nil, io.ErrUnexpectedEOF
	})
	if c.sendAppointment(t.Context(), mockRecipient, start) != "unknown" || calls != 1 {
		t.Fatal("ambiguous request must not be replayed")
	}
	a := app{}
	item := appointment{Phone: mockRecipient, Status: "scheduled", Source: "clinic", PatientID: "test"}
	for _, tc := range []appointment{item, {Phone: mockRecipient, Status: "scheduled", Source: "online", WhatsAppConsent: true}, {Phone: mockRecipient, Status: "waiting", Source: "walk_in", PatientID: "test", WhatsAppConsent: true}} {
		if a.confirmAppointment(t.Context(), "", tc, c) != "skipped" {
			t.Fatal("unexpected dispatch")
		}
	}
	t.Setenv("APPOINTMENT_CONFIRMATIONS_ENABLED", "")
	if newAppointmentClient().channels()["whatsapp"] {
		t.Fatal("reminder flag cannot enable confirmations")
	}
	t.Setenv("APPOINTMENT_CONFIRMATIONS_ENABLED", "true")
	t.Setenv("TWILIO_APPOINTMENT_CONTENT_SID", "")
	if newAppointmentClient().channels()["whatsapp"] {
		t.Fatal("reminder template cannot enable confirmations")
	}
}

func mockBookingDelivery(t *testing.T) *int {
	t.Helper()
	bookingTestEnv(t)
	previous := http.DefaultTransport
	t.Cleanup(func() { http.DefaultTransport = previous })
	calls := new(int)
	http.DefaultTransport = mockTwilio(func(r *http.Request) (*http.Response, error) {
		*calls++
		if r.FormValue("To") != "whatsapp:+919000000000" {
			t.Fatal("wrong recipient")
		}
		return &http.Response{StatusCode: 201, Body: io.NopCloser(strings.NewReader(`{"sid":"` + mockMessage + `","status":"queued"}`))}, nil
	})
	return calls
}
