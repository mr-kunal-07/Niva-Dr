package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Generate format-valid IDs from small fixture numbers for the mock transport.
var (
	mockAccount         = fmt.Sprintf("AC%032x", 1)
	mockTemplate        = fmt.Sprintf("HX%032x", 2)
	mockMessage         = fmt.Sprintf("SM%032x", 3)
	mockBookingTemplate = fmt.Sprintf("HX%032x", 4)
)

const (
	mockRecipient = "+12025550100"
	mockSender    = "+12025550101"
)

type mockTwilio func(*http.Request) (*http.Response, error)

func (f mockTwilio) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func fakeReminderClient(rt mockTwilio) reminderClient {
	return reminderClient{
		enabled: true, account: mockAccount, token: "test", waFrom: mockSender, smsFrom: mockSender,
		template: mockTemplate, client: &http.Client{Transport: rt},
	}
}

func TestReminderDateAndConsent(t *testing.T) {
	now := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	cases := []struct {
		date, send string
		valid      bool
	}{
		{"2026-01-01", "2026-01-01T18:29:59Z", true},
		{"2026-01-01", "2026-01-01T18:30:00Z", false}, // Midnight in India.
		{"2026-01-03", "2026-01-01T00:00:00Z", false},
		{"2026-02-30", "2026-02-05T12:00:00Z", false},
	}
	for _, tc := range cases {
		due, err := time.Parse(time.RFC3339, tc.send)
		if err != nil {
			t.Fatal(err)
		}
		v := reminderTimes{tc.date, due}
		if (v.validate(now) == "") != tc.valid {
			t.Errorf("Unexpected result for %v", tc)
		}
	}
	p := reminderContact{phone: mockRecipient, sms: true}
	if p.validate("sms", mockRecipient) != "" || p.validate("whatsapp", mockRecipient) == "" ||
		p.validate("sms", mockSender) == "" || p.validate("fax", mockRecipient) == "" {
		t.Fatal("Only the original consenting channel and contact should pass")
	}
	p.archived = true
	if p.validate("sms", mockRecipient) == "" {
		t.Fatal("Archived contact was allowed")
	}
}

func TestReminderDisabled(t *testing.T) {
	t.Setenv("TWILIO_ACCOUNT_SID", mockAccount)
	t.Setenv("TWILIO_AUTH_TOKEN", "test")
	t.Setenv("TWILIO_SMS_FROM", mockSender)
	t.Setenv("TWILIO_WHATSAPP_FROM", "whatsapp:"+mockSender)
	t.Setenv("TWILIO_WHATSAPP_CONTENT_SID", "")
	t.Setenv("REMINDERS_ENABLED", "")
	c := newReminderClient()
	c.client.Transport = mockTwilio(func(*http.Request) (*http.Response, error) {
		t.Fatal("Disabled channel made a request")
		return nil, nil
	})
	if c.channels()["sms"] || c.channels()["whatsapp"] {
		t.Fatal("Must opt in explicitly")
	}
	if c.send(context.Background(), "sms", mockRecipient, time.Now()).status != "failed" {
		t.Fatal("Expected disabled status")
	}
	t.Setenv("REMINDERS_ENABLED", "true")
	c = newReminderClient()
	if !c.channels()["sms"] || c.channels()["whatsapp"] {
		t.Fatal("WhatsApp requires a content SID")
	}
	t.Setenv("TWILIO_WHATSAPP_CONTENT_SID", mockTemplate)
	if !newReminderClient().channels()["whatsapp"] {
		t.Fatal("Valid WhatsApp configuration rejected")
	}
}

func TestReminderSubmissionAndReceipt(t *testing.T) {
	for _, channel := range []string{"whatsapp", "sms"} {
		t.Run(channel, func(t *testing.T) {
			calls := 0
			c := fakeReminderClient(func(r *http.Request) (*http.Response, error) {
				calls++
				account, token, ok := r.BasicAuth()
				if !ok || account != mockAccount || token != "test" || r.URL.Host != "api.twilio.com" || r.URL.Scheme != "https" {
					t.Fatal("Invalid Twilio request")
				}
				endpoint := "/2010-04-01/Accounts/" + mockAccount + "/Messages"
				state := "queued"
				if calls == 1 {
					if r.Method != "POST" || r.URL.Path != endpoint+".json" {
						t.Fatal("Expected messages POST")
					}
					if err := r.ParseForm(); err != nil {
						t.Fatal(err)
					}
					f := r.PostForm
					if channel == "sms" {
						if f.Get("From") != mockSender || f.Get("To") != mockRecipient || f.Get("Body") != "Your follow-up is on 05/06/2026. Reply STOP to unsubscribe." || f.Has("ContentSid") {
							t.Fatal("Invalid SMS request")
						}
					} else if f.Get("From") != "whatsapp:"+mockSender || f.Get("To") != "whatsapp:"+mockRecipient ||
						f.Get("ContentSid") != mockTemplate || f.Get("ContentVariables") != `{"1":"05/06/2026"}` || f.Has("Body") {
						t.Fatal("Invalid approved-template request")
					}
				} else {
					if r.Method != "GET" || r.URL.Path != endpoint+"/"+mockMessage+".json" {
						t.Fatal("Expected read-only status query")
					}
					state = "delivered"
				}
				payload := `{"sid":"` + mockMessage + `","status":"` + state + `"}`
				return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(payload))}, nil
			})
			result := c.send(context.Background(), channel, mockRecipient, time.Date(2026, 6, 5, 0, 0, 0, 0, time.UTC))
			if result.status != "accepted" || result.sid != mockMessage {
				t.Fatal("A queued provider response must be accepted only")
			}
			if c.request(context.Background(), result.sid, nil).status != "delivered" || calls != 2 {
				t.Fatal("Missing delivery receipt")
			}
		})
	}
}

func TestReminderFailures(t *testing.T) {
	for _, tc := range []struct {
		code              int
		payload, expected string
	}{
		{0, "", "unknown"},
		{500, "", "unknown"},
		{400, "secret provider message", "failed"},
		{201, "{}", "unknown"},
		{201, `{"sid":"` + mockMessage + `","status":"undelivered"}`, "failed"},
	} {
		calls := 0
		c := fakeReminderClient(func(r *http.Request) (*http.Response, error) {
			calls++
			if tc.code == 0 {
				return nil, errors.New("secret network details")
			}
			return &http.Response{StatusCode: tc.code, Body: io.NopCloser(strings.NewReader(tc.payload))}, nil
		})
		result := c.request(context.Background(), "", url.Values{})
		if result.status != tc.expected || strings.Contains(result.reason, "secret") || calls != 1 {
			t.Errorf("Unexpected result for response %d", tc.code)
		}
	}
}

// Requires an empty disposable local PostgreSQL instance. The database, role,
// host and fake HTTP transport are fixed. The real DATABASE_URL is never read.
func TestReminderQueue(t *testing.T) {
	port, err := strconv.Atoi(os.Getenv("NIVA_DISPOSABLE_REMINDER_TEST_PORT"))
	if err != nil || port < 1024 || port > 65535 {
		t.Skip("No disposable reminder test database requested")
	}
	cfg, err := pgxpool.ParseConfig(fmt.Sprintf("host=127.0.0.1 port=%d dbname=niva_disposable_reminders user=niva_runtime sslmode=disable", port))
	if err != nil {
		t.Fatal(err)
	}
	cfg.ConnConfig.Password = os.Getenv("NIVA_DISPOSABLE_REMINDER_TEST_PASSWORD")
	ctx := t.Context()
	db, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var safe bool
	if err = db.QueryRow(ctx, `SELECT current_database()='niva_disposable_reminders' AND inet_server_addr()='127.0.0.1'::inet AND NOT EXISTS (SELECT FROM niva.owners)`).Scan(&safe); err != nil || !safe {
		t.Fatalf("Requires a clean test database: %v", err)
	}
	var owner, pid string
	err = db.QueryRow(ctx, `INSERT INTO niva.owners(email,password_hash) VALUES('test@example.org','disabled') RETURNING id::text`).Scan(&owner)
	if err != nil {
		t.Fatal(err)
	}
	err = db.QueryRow(ctx, `INSERT INTO niva.patients(owner_id,name,dob,gender,phone,sms_consent)
        VALUES ($1,'Example','2000-01-01','Other',$2,true) RETURNING id::text`, owner, mockRecipient).Scan(&pid)
	if err != nil {
		t.Fatal(err)
	}
	a := &app{db: db}
	ctx = context.WithValue(ctx, userKey{}, user{ID: owner})
	call := func(method, path, body string, expected int) string {
		t.Helper()
		r := httptest.NewRequestWithContext(ctx, method, path, strings.NewReader(body))
		w := httptest.NewRecorder()
		if method == "PATCH" {
			r.SetPathValue("id", strings.TrimPrefix(path, "/api/reminders/"))
			a.updateReminder(w, r)
		} else {
			a.reminders(w, r)
		}
		if w.Code != expected {
			t.Fatalf("%s %s returned %d: %s", method, path, w.Code, w.Body)
		}
		return w.Body.String()
	}
	due := time.Now().Add(time.Hour).Format(time.RFC3339)
	follow := time.Now().In(ist).AddDate(0, 0, 2).Format(time.DateOnly)
	body := fmt.Sprintf(`{"patientId":"%s","channel":"sms","dueAt":"%s","followUp":"%s"}`, pid, due, follow)
	call("POST", "/api/reminders", strings.Replace(body, "sms", "whatsapp", 1), 409)
	call("POST", "/api/reminders", body, 200)
	call("POST", "/api/reminders", body, 409)
	var list struct {
		Total     int
		Reminders []reminder
	}
	raw := call("GET", "/api/reminders?patientId="+pid+"&status=scheduled", "", 200)
	if err = json.Unmarshal([]byte(raw), &list); err != nil || list.Total != 1 || len(list.Reminders) != 1 {
		t.Fatalf("Unexpected list %s", raw)
	}
	path := "/api/reminders/" + list.Reminders[0].ID
	call("PATCH", path, fmt.Sprintf(`{"action":"reschedule","dueAt":"%s"}`, due), 200)
	call("PATCH", path, `{"action":"cancel"}`, 200)
	call("POST", "/api/reminders", body, 200)
	exec := func(q string, args ...any) {
		t.Helper()
		if _, err := db.Exec(ctx, q, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec(`UPDATE niva.reminders SET due_at=now()-interval '1 minute'`)
	// Simulate contact/consent changes and a process crash between claim and receipt.
	exec(`INSERT INTO niva.reminders(owner_id,patient_id,recipient,channel,due_at,follow_up,status,updated_at)
        VALUES ($1,$2,$3,'whatsapp',now(),current_date+3,'scheduled',now()),
               ($1,$2,$4,'sms',now(),current_date+4,'scheduled',now()),
               ($1,$2,$3,'sms',now(),current_date-2,'scheduled',now()),
               ($1,$2,$3,'sms',now(),current_date+5,'sending',now()-interval '6 minutes')`,
		owner, pid, mockRecipient, mockSender)
	var submits, receipts atomic.Int32
	client := fakeReminderClient(func(r *http.Request) (*http.Response, error) {
		status := "queued"
		if r.Method == "POST" {
			submits.Add(1)
		} else {
			receipts.Add(1)
			status = "delivered"
		}
		data := `{"sid":"` + mockMessage + `","status":"` + status + `"}`
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(data))}, nil
	})
	results := make(chan error, 4)
	for i := 0; i < 4; i++ {
		go func() { results <- a.reminderBatch(ctx, client) }()
	}
	for i := 0; i < 4; i++ {
		if err := <-results; err != nil {
			t.Error(err)
		}
	}
	if submits.Load() != 1 || receipts.Load() != 0 {
		t.Fatalf("Duplicate, missing or premature request: %d, %d", submits.Load(), receipts.Load())
	}
	exec(`UPDATE niva.reminders SET updated_at=now()-interval '1 hour' WHERE status='accepted'`)
	if err = a.reminderBatch(ctx, client); err != nil {
		t.Fatal(err)
	}
	if submits.Load() != 1 || receipts.Load() != 1 {
		t.Fatal("Expected one send and one receipt query")
	}
	for status, count := range map[string]int{"cancelled": 3, "unknown": 1, "failed": 1, "delivered": 1} {
		raw = call("GET", "/api/reminders?status="+status, "", 200)
		if err = json.Unmarshal([]byte(raw), &list); err != nil || list.Total != count {
			t.Fatalf("Unexpected %s count: %s", status, raw)
		}
	}
}
