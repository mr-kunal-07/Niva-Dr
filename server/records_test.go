package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestPatientNormalization(t *testing.T) {
	now := time.Date(2026, 8, 3, 12, 0, 0, 0, time.UTC)
	for phone, expected := range map[string]string{
		"99999 00000":       "+919999900000",
		"91-99999-00000":    "+919999900000",
		"+91 99999 00000":   "+919999900000",
		"+1 (415) 555-0100": "+14155550100",
	} {
		p := patientFields{Name: "  Test Patient ", Phone: phone, Gender: "Other", DOB: "1992-02-29", BloodGroup: "AB-"}
		if msg := p.validate(now); msg != "" || p.Phone != expected || p.Name != "Test Patient" {
			t.Errorf("unexpected normalization for %q, got %q, %q (%s)", phone, p.Phone, p.Name, msg)
		}
	}
}

func TestRejectInvalidRecordFields(t *testing.T) {
	now := time.Date(2026, 8, 3, 12, 0, 0, 0, time.UTC)
	for name, change := range map[string]func(*patientFields){
		"name":         func(p *patientFields) { p.Name = "  " },
		"email":        func(p *patientFields) { p.Email = "someone <test@example.org>" },
		"invalid date": func(p *patientFields) { p.DOB = "1995-02-29" },
		"future":       func(p *patientFields) { p.DOB = "2026-08-04" },
		"phone":        func(p *patientFields) { p.Phone = "123bad34567" },
		"allergies":    func(p *patientFields) { p.Allergies = strings.Repeat("x", 4001) },
		"address":      func(p *patientFields) { p.Address = "invalid\x00text" },
		"blood group":  func(p *patientFields) { p.BloodGroup = "X+" },
		"gender":       func(p *patientFields) { p.Gender = "invalid" },
	} {
		p := patientFields{Name: "Test Patient", DOB: "1992-02-29", Gender: "Unspecified", Phone: "+919999900000"}
		change(&p)
		if p.validate(now) == "" {
			t.Errorf("invalid %s accepted", name)
		}
	}
}

func TestVisitDatesUseClinicMidnight(t *testing.T) {
	midnight := time.Date(2026, 8, 3, 18, 30, 0, 0, time.UTC)
	visit := visitFields{VisitedOn: "2026-08-04", Complaint: "  Follow-up  "}
	if visit.validate(midnight.Add(-time.Second)) == "" {
		t.Error("accepted a future visit")
	}
	if visit.validate(midnight) != "" || visit.Complaint != "Follow-up" {
		t.Error("expected visit on clinic date")
	}
	visit.Complaint = "  "
	if visit.validate(midnight) == "" {
		t.Error("accepted empty visit reason")
	}
}

func TestDashboardWindow(t *testing.T) {
	now := time.Date(2024, 2, 29, 19, 0, 0, 0, time.UTC)
	for _, test := range []struct {
		period string
		days   int
		first  string
		last   string
	}{
		{"day", 1, "Today", "Today"},
		{"week", 7, "Sat", "Fri"},
		{"month", 30, "01/02/2024", "01/03/2024"},
		{"", 7, "Sat", "Fri"},
	} {
		start, end, trend := dashboardWindow(test.period, now)
		if end.UTC().Format(time.RFC3339) != "2024-03-01T18:30:00Z" || end.Sub(start) != time.Duration(test.days)*24*time.Hour {
			t.Errorf("%s has unexpected boundaries %s to %s", test.period, start, end)
		}
		if len(trend) != test.days || trend[0].Label != test.first || trend[len(trend)-1].Label != test.last {
			t.Errorf("%s has unexpected labels or count %v", test.period, trend)
		}
		for _, row := range trend {
			if row.Patients != 0 || row.Visits != 0 {
				t.Fatal("trend should be zero-filled")
			}
		}
	}
	if _, _, trend := dashboardWindow("bogus", now); trend != nil {
		t.Error("invalid period accepted")
	}
}

func TestRecordBadRequestsDoNotReachDB(t *testing.T) {
	a := &app{}
	for _, test := range []struct {
		path   string
		fn     http.HandlerFunc
		status int
	}{
		{"/api/patients?page=-1", a.patients, 400},
		{"/api/patients?limit=9000", a.patients, 400},
		{"/api/patients?archived=yes", a.patients, 400},
		{"/api/dashboard?period=invalid", a.dashboard, 400},
		{"/api/patients/not-a-uuid", a.patient, 404},
		{"/api/patients/not-a-uuid/photo", a.patientPhoto, 404},
	} {
		req := httptest.NewRequest("GET", test.path, nil)
		req.SetPathValue("id", "not-a-uuid")
		w := httptest.NewRecorder()
		test.fn(w, req)
		if w.Code != test.status {
			t.Errorf("%s returned %d", test.path, w.Code)
		}
	}
}

func TestPatientJSONContract(t *testing.T) {
	in := `{"name":"Sample","dob":"1995-09-10","smsConsent":true,"whatsappConsent":true,"updatedAt":"2026-02-01T05:10:11.654321Z"}`
	var p patientRecord
	if err := json.Unmarshal([]byte(in), &p); err != nil {
		t.Fatal(err)
	}
	if p.Name != "Sample" || !p.SMSConsent || !p.WhatsAppConsent || p.UpdatedAt.Nanosecond() != 654321000 {
		t.Fatal("patient fields or version not retained")
	}
	if n := recordNumber.FindStringSubmatch("NV-0042"); n == nil || n[1] != "42" {
		t.Error("formatted patient ID not recognized")
	}
}
