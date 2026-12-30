package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func TestBookingAvailability(t *testing.T) {
	day, err := calendarDay("2028-02-29")
	if err != nil {
		t.Fatal(err)
	}
	h := defaultBookingHours()
	h.Days[day.Weekday()] = workingDay{Open: true, Start: "09:00", End: "10:32"}
	if err = h.validate(); err != nil {
		t.Fatal(err)
	}
	now := time.Date(2028, 2, 29, 3, 30, 0, 0, time.UTC)
	// Same-minute, partially overlapping old reservations, and trailing fragments are unavailable.
	busy := []occupiedSlot{{Start: 9*60 + 31, Duration: 26}}
	if got := h.available(day, now, busy); !slices.Equal(got, []string{"09:15", "10:00", "10:15"}) {
		t.Fatal(got)
	}
	h.Blocked = []string{"2028-02-29"}
	if got := h.available(day, now, nil); len(got) != 0 {
		t.Fatal(got)
	}
	h.Blocked = []string{"2027-02-29"}
	if h.validate() == nil {
		t.Fatal("accepted invalid leap day")
	}
	h.Blocked = []string{}
	for _, clock := range []string{"9:00", "24:00", "09:60", "09:01", "08:00", ""} {
		h.Days[day.Weekday()].End = clock
		if h.validate() == nil {
			t.Fatal(clock)
		}
	}
}

func TestBookingGuards(t *testing.T) {
	now := time.Date(2029, 12, 31, 18, 30, 0, 0, time.UTC)
	current := appointment{Date: "2030-01-01", Status: "scheduled", Version: 2}
	change := changeBooking{Status: "checked_in", Version: 2}
	if _, err := change.operation(current, now); err != nil {
		t.Fatal(err)
	}
	if _, err := change.operation(current, now.Add(-time.Second)); err == nil {
		t.Fatal("early check-in")
	}
	for _, s := range []string{"no_show", "completed", "cancelled"} {
		current.Status = s
		if _, err := change.operation(current, now); err == nil {
			t.Fatal("modified ended appointment", s)
		}
	}
	current.Status = "waiting"
	current.Version++
	if _, err := change.operation(current, now); err == nil {
		t.Fatal("stale version")
	}
	req := bookingRequest{Name: "Sample", Phone: "90000 00000"}
	if req.validate(true) != nil || req.Phone != "+919000000000" {
		t.Fatal("normalization")
	}
	req.PatientID = "6e9a17e2-04ed-4290-981c-03636d0aca12"
	if req.validate(true) == nil {
		t.Fatal("public patient link")
	}
	req.PatientID = ""
	req.WalkIn = true
	if req.validate(true) == nil {
		t.Fatal("public queue bypass")
	}
}

// Opt in with NIVA_BOOKING_TEST_URL from a new, disposable test-db.ps1 cluster.
// This test creates the first owner and exercises the runtime role, never an
// administrator. It intentionally refuses existing clinics and non-test ports.
func TestBookingAPI(t *testing.T) {
	dsn := os.Getenv("NIVA_BOOKING_TEST_URL")
	if dsn == "" {
		t.Skip("requires empty local booking test cluster")
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil || cfg.ConnConfig.Host != "127.0.0.1" || (cfg.ConnConfig.Port != 55439 && cfg.ConnConfig.Port != 55440) || cfg.ConnConfig.User != "niva_runtime" || len(cfg.ConnConfig.Fallbacks) != 0 {
		t.Fatal("refusing non-test DB")
	}
	db, err := pgxpool.NewWithConfig(t.Context(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var empty bool
	if err = db.QueryRow(t.Context(), "SELECT NOT EXISTS(SELECT FROM niva.owners)").Scan(&empty); err != nil || !empty {
		t.Fatal("requires an empty test database")
	}
	sends := mockBookingDelivery(t)
	a := app{db: db}
	handler := a.handler(t.TempDir())
	var cookie *http.Cookie
	request := func(method, path string, data any) *httptest.ResponseRecorder {
		buf, _ := json.Marshal(data)
		r := httptest.NewRequest(method, "http://127.0.0.1:18787/api/"+path, bytes.NewReader(buf))
		r.RemoteAddr = "127.0.0.1:54321"
		r.Header.Set("X-Niva", "1")
		if cookie != nil && !strings.HasPrefix(path, "book/") {
			r.AddCookie(cookie)
		}
		out := httptest.NewRecorder()
		handler.ServeHTTP(out, r)
		return out
	}
	check := func(method, path string, data any, status int, dest any) *httptest.ResponseRecorder {
		t.Helper()
		out := request(method, path, data)
		if out.Code != status {
			t.Fatalf("%s %.20s expected %d got %d: %s", method, path, status, out.Code, out.Body)
		}
		if dest != nil {
			if err := json.Unmarshal(out.Body.Bytes(), dest); err != nil {
				t.Fatal(err)
			}
		}
		return out
	}
	check("GET", "appointments/settings", nil, 401, nil)
	signup := check("POST", "setup", map[string]string{"email": "bookings@example.test", "password": "sample_booking_password"}, 200, nil)
	cookie = signup.Result().Cookies()[0]
	var patient patientRecord
	check("POST", "patients", patientFields{Name: "Example", Phone: "9000000000", Gender: "Unspecified", DOB: "1990-01-01", WhatsAppConsent: true}, 201, &patient)
	var settings bookingSettings
	check("GET", "appointments/settings", nil, 200, &settings)
	if settings.Token != "" || settings.Enabled || len(settings.Days) != 7 {
		t.Fatal("unexpected default settings")
	}
	settings.Enabled = true
	settings.Days[0].Open = true
	check("PUT", "appointments/settings", settings, 200, &settings)
	if len(settings.Token) != 43 {
		t.Fatal("missing token")
	}
	day := time.Now().In(ist).AddDate(0, 0, 3).Format(time.DateOnly)
	public := "book/" + settings.Token
	check("GET", public+"?date="+day, nil, 200, nil)
	guest := bookingRequest{Name: "Guest", Phone: patient.Phone, Date: day, Time: "09:00"}
	// Two patients contend for the same slot. Only one receives confirmation.
	done := make(chan *httptest.ResponseRecorder, 2)
	for range 2 {
		go func() { done <- request("POST", public, guest) }()
	}
	won, lost := <-done, <-done
	if lost.Code == 200 {
		won, lost = lost, won
	}
	if won.Code != 200 || lost.Code != 409 || !strings.Contains(won.Body.String(), "confirmed") || strings.Contains(won.Body.String(), patient.Phone) || strings.Contains(won.Body.String(), "patientId") {
		t.Fatalf("double booking %d / %d: %s %s", won.Code, lost.Code, won.Body, lost.Body)
	}
	var calendar struct {
		Appointments []appointment `json:"appointments"`
	}
	check("GET", "appointments?from="+day+"&to="+day, nil, 200, &calendar)
	if len(calendar.Appointments) != 1 || calendar.Appointments[0].PatientID != "" || calendar.Appointments[0].Name != "Guest" {
		t.Fatal("unverified patient match")
	}
	settings.Blocked = []string{day}
	check("PUT", "appointments/settings", settings, 409, nil)
	settings.Blocked = []string{}
	settings.Duration = 10
	check("PUT", "appointments/settings", settings, 200, &settings)
	var slots struct {
		Slots []string `json:"slots"`
	}
	check("GET", public+"?date="+day, nil, 200, &slots)
	if len(slots.Slots) == 0 || slots.Slots[0] != "09:20" {
		t.Fatal("missed overlapping 15-minute reservation")
	}
	link := "appointments/" + calendar.Appointments[0].ID
	var updated appointment
	check("PATCH", link, changeBooking{Version: 1, PatientID: patient.ID}, 200, &updated)
	if updated.Name != "Example" || updated.Version != 2 {
		t.Fatal("link failed")
	}
	check("PATCH", link, changeBooking{Version: 1, Status: "cancelled"}, 409, nil)
	if *sends != 0 {
		t.Fatal("public reservations and links must not send")
	}
	check("PATCH", link, changeBooking{Version: 2, Date: day, Time: "09:00"}, 400, nil)
	check("PATCH", link, changeBooking{Version: 2, Date: day, Time: "09:20"}, 200, &updated)
	if *sends != 1 || updated.Confirmation != "accepted" {
		t.Fatal("reschedule confirmation", updated.Confirmation, *sends)
	}
	stale := updated
	check("PATCH", link, changeBooking{Version: 3, Status: "cancelled"}, 200, &updated)
	check("PATCH", link, changeBooking{Version: 4, Status: "scheduled"}, 409, nil)
	check("POST", "appointments", bookingRequest{PatientID: patient.ID, Date: day, Time: "09:20"}, 200, &updated)
	if *sends != 2 || updated.Confirmation != "accepted" {
		t.Fatal("booking confirmation", updated.Confirmation, *sends)
	}
	var owner string
	if err = db.QueryRow(t.Context(), "SELECT id::text FROM niva.owners").Scan(&owner); err != nil {
		t.Fatal(err)
	}
	if a.confirmAppointment(t.Context(), owner, stale, newAppointmentClient()) != "skipped" {
		t.Fatal("stale reservation sent")
	}
	booking := updated
	walk := bookingRequest{PatientID: patient.ID, WalkIn: true}
	check("POST", "appointments", walk, 200, &updated)
	check("POST", "appointments", walk, 409, nil)
	for _, status := range []string{"checked_in", "waiting", "in_consultation", "completed"} {
		check("PATCH", "appointments/"+updated.ID, changeBooking{Version: updated.Version, Status: status}, 200, &updated)
	}
	check("POST", "appointments", walk, 200, &updated)
	check("PATCH", "appointments/"+updated.ID, changeBooking{Version: updated.Version, Status: "no_show"}, 200, &updated)
	patient.Archived = true
	check("PUT", "patients/"+patient.ID, struct {
		patientFields
		UpdatedAt time.Time `json:"updatedAt"`
	}{patient.patientFields, patient.UpdatedAt}, 200, nil)
	check("POST", "appointments", walk, 404, nil)
	check("GET", "appointments?from="+day+"&to="+day, nil, 200, &calendar)
	if len(calendar.Appointments) != 2 || calendar.Appointments[1].Status != "cancelled" {
		t.Fatal("archiving left pending appointment")
	}
	settings.Blocked = []string{day}
	check("PUT", "appointments/settings", struct {
		bookingSettings
		Rotate bool `json:"rotate"`
	}{settings, true}, 200, &settings)
	check("GET", public+"?date="+day, nil, 404, nil)
	public = "book/" + settings.Token
	check("GET", public+"?date="+day, nil, 200, &slots)
	if len(slots.Slots) != 0 {
		t.Fatal("published blocked slots")
	}
	check("POST", public, guest, 409, nil)
	settings.Enabled = false
	check("PUT", "appointments/settings", settings, 200, nil)
	check("GET", public+"?date="+day, nil, 404, nil)
	check("POST", public, guest, 404, nil)
	if a.confirmAppointment(t.Context(), owner, booking, newAppointmentClient()) != "skipped" || *sends != 2 {
		t.Fatal("unexpected dispatch after archive")
	}
}
