package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"net/http/httptest"
	"os"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestVisitPayment(t *testing.T) {
	for _, tc := range []struct {
		total, paid, method string
		valid               bool
	}{
		{"", "", "", true}, {"0", "0", "", true}, {"1", "0.00", "Cash", true}, {"1.2", "1.20", "UPI", true}, {"9999999999.99", "9999999999.99", "Card", true}, {"10", "0.01", "Bank transfer", true},
		{"", "5", "Cash", false}, {"1", "0.001", "Cash", false}, {"1", "1.01", "UPI", false}, {"1", "1", "", false}, {"1", "1", "Other", false}, {"1", "-1", "Cash", false}, {"1", "", "Cash", false}, {"1", "1e2", "Cash", false},
	} {
		v := visitFields{Complaint: "Test", VisitedOn: "2001-02-03", TotalCharge: tc.total, AmountPaid: tc.paid, PaymentMethod: tc.method}
		if msg := v.validate(time.Now()); (msg == "") != tc.valid {
			t.Errorf("case %+v returned %q", tc, msg)
		}
	}
}

func TestVisitFileBoundaries(t *testing.T) {
	file := visitUpload{Name: "report.pdf", Data: "data:application/pdf;base64," + base64.StdEncoding.EncodeToString([]byte("%PDF-1.7\n%%EOF"))}
	if err := validateUploads([]visitUpload{file}); err != nil {
		t.Fatal(err)
	}
	for _, upload := range [][]visitUpload{
		{file, file, file, file},
		{{Name: "../report.pdf", Data: file.Data}}, {{Name: "test.pdf.exe", Data: file.Data}},
		{{Name: "fake.jpg", Data: file.Data}}, {{Name: "bad.pdf", Data: "data:application/pdf;base64,Zm9v"}},
		{{Name: "bad.jpg", Data: "data:image/jpeg;base64,Zm9v"}}, {{Name: "zip.pdf", Data: "data:application/pdf;base64," + strings.Repeat("A", 7<<20)}},
	} {
		if err := validateUploads(upload); err == nil {
			t.Error("invalid file accepted")
		}
	}
}

// Explicitly opt in with a disposable local test-db.ps1 cluster. The clinic
// DATABASE_URL is deliberately ignored. The account cannot be a real doctor.
func TestConsultationHTTP(t *testing.T) {
	url := os.Getenv("NIVA_CONSULTATION_TEST_DB")
	if url == "" {
		t.Skip("set NIVA_CONSULTATION_TEST_DB for isolated PostgreSQL tests")
	}
	cfg, err := pgxpool.ParseConfig(url)
	if err != nil || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.User != "niva_runtime" || len(cfg.ConnConfig.Fallbacks) > 0 || (cfg.ConnConfig.Port != 55449 && cfg.ConnConfig.Port != 55439) {
		t.Fatal("use the disposable test database only")
	}
	db, err := pgxpool.NewWithConfig(t.Context(), cfg)
	if err != nil {
		t.Fatal("test connection failed")
	}
	defer db.Close()
	h := (&app{db: db}).handler(t.TempDir())
	var session *http.Cookie
	call := func(method, path string, in any) *httptest.ResponseRecorder {
		payload, _ := json.Marshal(in)
		req := httptest.NewRequest(method, "http://127.0.0.1/api/"+path, bytes.NewReader(payload))
		req.RemoteAddr = "127.0.0.1:12345"
		req.Header.Set("X-Niva", "1")
		if session != nil {
			req.AddCookie(session)
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		return w
	}
	check := func(method, path string, in any, code int, out any) *httptest.ResponseRecorder {
		t.Helper()
		w := call(method, path, in)
		if w.Code != code {
			t.Fatalf("%s %s expected %d, got %d: %s", method, path, code, w.Code, w.Body.String())
		}
		if out != nil {
			if err := json.Unmarshal(w.Body.Bytes(), out); err != nil {
				t.Fatal(err)
			}
		}
		return w
	}
	check("GET", "consultation-tools", nil, 401, nil)
	var state struct{ Setup bool }
	check("GET", "session", nil, 200, &state)
	route := "login"
	if state.Setup {
		route = "setup"
	}
	session = check("POST", route, map[string]string{"email": "test-visit@example.test", "password": "Only a sample 50201!"}, 200, nil).Result().Cookies()[0]
	var p patientRecord
	check("POST", "patients", patientFields{Name: "Consultation Sample", Phone: "9000000000", Gender: "Unspecified", DOB: "1990-01-01"}, 201, &p)
	base := "patients/" + p.ID
	period := "dashboard?period=custom&from=2022-04-17&to=2022-04-17"
	var initial clinicDashboard
	check("GET", period, nil, 200, &initial)
	verifyTotals := func(visits int64, paid float64) {
		t.Helper()
		var result clinicDashboard
		check("GET", period, nil, 200, &result)
		if result.Visits != initial.Visits+visits || math.Abs(result.Paid-initial.Paid-paid) > 0.00001 || len(result.Trend) != 1 || math.Abs(result.Trend[0].Paid-result.Paid) > 0.00001 {
			t.Fatal("dashboard counts or receipts drifted")
		}
	}
	// Inspect the underlying tables without visibility filters. A hidden visit
	// and inaccessible report files must not pass as a permanent deletion.
	type visitReader interface {
		QueryRow(context.Context, string, ...any) pgx.Row
	}
	verifyVisitRows := func(q visitReader, id string, visits, revisions, files int) {
		t.Helper()
		var actual [3]int
		err := q.QueryRow(t.Context(), `SELECT
			(SELECT count(*) FROM niva.visits WHERE id=$1),
			(SELECT count(*) FROM niva.visit_revisions WHERE visit_id=$1),
			(SELECT count(*) FROM niva.visit_files WHERE visit_id=$1)`, id).
			Scan(&actual[0], &actual[1], &actual[2])
		if err != nil {
			t.Fatal(err)
		}
		if want := [3]int{visits, revisions, files}; actual != want {
			t.Fatalf("stored visits, revisions and files: got %v, want %v", actual, want)
		}
	}
	verifyDraft := func(want bool) {
		t.Helper()
		var present bool
		if err := db.QueryRow(t.Context(), "SELECT EXISTS(SELECT FROM niva.visit_drafts WHERE patient_id=$1)", p.ID).Scan(&present); err != nil {
			t.Fatal(err)
		}
		if present != want {
			t.Fatalf("stored draft present: got %t, want %t", present, want)
		}
	}
	draft := base + "/draft"
	var d draftRecord
	check("GET", draft, nil, 200, &d)
	if d.Version != 0 {
		t.Fatal("unexpected draft")
	}
	d.Fields.Notes = "Incomplete"
	check("PUT", draft, d, 200, &d)
	first := d.Version
	check("PUT", draft, d, 200, &d)
	check("DELETE", fmt.Sprintf("%s?version=%d", draft, first), nil, 409, nil)
	check("PUT", draft, draftRecord{Version: first}, 409, nil)
	check("GET", draft, nil, 200, &d)
	if d.Version <= first || d.Fields.Notes != "Incomplete" {
		t.Fatal("draft overwritten")
	}
	raw := []byte("%PDF-1.7\n%%EOF")
	in := consultationInput{draftFields: draftFields{visitFields: visitFields{Complaint: "Test", Treatment: "RepeatedEntry", Diagnosis: "Legacy", VisitedOn: "2022-04-17", TotalCharge: "65", AmountPaid: "66.40", PaymentMethod: "UPI"}}, DraftVersion: d.Version, Attachments: []visitUpload{{Name: "report.pdf", Data: "data:application/pdf;base64," + base64.StdEncoding.EncodeToString(raw)}}}
	var v visitRecord
	check("POST", base+"/visits", in, 400, nil)
	in.AmountPaid = "35.40"
	check("POST", base+"/visits", in, 201, &v)
	check("POST", base+"/visits", in, 409, nil)
	verifyTotals(1, 35.40)
	if v.Version != 1 || v.AmountPaid != "35.40" || len(v.Attachments) != 1 {
		t.Fatal("visit not saved")
	}
	visit := base + "/visits/" + v.ID
	file := visit + "/attachments/" + v.Attachments[0].ID
	resp := check("GET", file, nil, 200, nil)
	if !bytes.Equal(resp.Body.Bytes(), raw) || !strings.HasPrefix(resp.Header().Get("Content-Disposition"), "attachment") {
		t.Fatal("incorrect file response")
	}
	check("GET", draft, nil, 200, &d)
	if d.Version != 0 {
		t.Fatal("saved draft retained")
	}
	verifyDraft(false)
	d.VisitID = v.ID
	d.Fields.Version = v.Version
	check("PUT", draft, d, 200, &d)
	check("DELETE", visit+"?version=1", nil, 409, nil)
	verifyVisitRows(db, v.ID, 1, 0, 1)
	verifyDraft(true)
	check("DELETE", fmt.Sprintf("%s?version=%d", draft, d.Version), nil, 200, nil)
	verifyDraft(false)
	in.Version = 1
	in.DraftVersion = 0
	in.Attachments = nil
	in.AmountPaid = "60"
	in.Diagnosis = ""
	results := make(chan int, 2)
	for range 2 {
		go func() { results <- call("PUT", visit, in).Code }()
	}
	codes := []int{<-results, <-results}
	slices.Sort(codes)
	if !slices.Equal(codes, []int{200, 409}) {
		t.Fatalf("concurrent corrections %v", codes)
	}
	check("DELETE", visit+"?version=1", nil, 409, nil)
	check("DELETE", visit, nil, 400, nil)
	check("DELETE", visit+"?version=bad", nil, 400, nil)
	check("DELETE", visit+"?version=0", nil, 400, nil)
	verifyTotals(1, 60)
	var second patientRecord
	check("POST", "patients", patientFields{Name: "Second Sample", Phone: "9000000000", Gender: "Unspecified", DOB: "1990-01-01"}, 201, &second)
	check("GET", strings.Replace(file, p.ID, second.ID, 1), nil, 404, nil)
	check("GET", strings.Replace(visit, p.ID, second.ID, 1)+"/revisions", nil, 404, nil)
	check("DELETE", strings.Replace(visit, p.ID, second.ID, 1)+"?version=2", nil, 404, nil)
	verifyVisitRows(db, v.ID, 1, 1, 1)
	var history []visitRecord
	check("GET", visit+"/revisions", nil, 200, &history)
	if len(history) != 1 || history[0].Version != 1 || history[0].AmountPaid != "35.40" || len(history[0].Attachments) != 1 {
		t.Fatal("revision mismatch")
	}
	var profile struct{ Visits []visitRecord }
	check("GET", base, nil, 200, &profile)
	if len(profile.Visits) != 1 || profile.Visits[0].Version != 2 || profile.Visits[0].Diagnosis != "Legacy" {
		t.Fatal("correction lost")
	}
	in.Version = 0
	// A same-day visit can even use the same filename. Only the selected
	// visit's report should be removed.
	otherRaw := []byte("%PDF-1.7\n%Second report\n%%EOF")
	in.Attachments = []visitUpload{{Name: "report.pdf", Data: "data:application/pdf;base64," + base64.StdEncoding.EncodeToString(otherRaw)}}
	var other visitRecord
	check("POST", base+"/visits", in, 201, &other)
	if len(other.Attachments) != 1 {
		t.Fatal("missing report on second visit")
	}
	otherVisit := base + "/visits/" + other.ID
	otherFile := otherVisit + "/attachments/" + other.Attachments[0].ID
	verifyVisitRows(db, other.ID, 1, 0, 1)
	verifyTotals(2, 120)
	template := consultationTemplate{Name: "Test " + p.ID, Notes: "Template text"}
	var saved consultationTemplate
	check("POST", "consultation-tools", template, 201, &saved)
	check("POST", "consultation-tools", template, 409, nil)
	var tools struct {
		Templates   []consultationTemplate
		Suggestions []string
	}
	check("GET", "consultation-tools", nil, 200, &tools)
	if !slices.Contains(tools.Templates, saved) || !slices.Contains(tools.Suggestions, "RepeatedEntry") {
		t.Fatal("missing consultation tools")
	}
	check("DELETE", "consultation-tools/"+saved.ID, nil, 200, nil)
	var retained bool
	if err := db.QueryRow(t.Context(), "SELECT EXISTS(SELECT FROM niva.consultation_templates WHERE id=$1)", saved.ID).Scan(&retained); err != nil {
		t.Fatal(err)
	}
	if retained {
		t.Fatal("deleted template retained")
	}
	// The application may delete only through the scoped function. Check
	// that a rollback restores both the visit and all dependent records.
	var directDelete bool
	if err := db.QueryRow(t.Context(), `SELECT has_table_privilege('niva.visits','DELETE')
		OR has_table_privilege('niva.visit_revisions','DELETE')
		OR has_table_privilege('niva.visit_files','DELETE')`).Scan(&directDelete); err != nil {
		t.Fatal(err)
	}
	if directDelete {
		t.Fatal("runtime role has unrestricted visit deletion privileges")
	}
	func() {
		tx, err := db.Begin(t.Context())
		if err != nil {
			t.Fatal(err)
		}
		defer tx.Rollback(t.Context())
		tryDelete := func(version int) bool {
			t.Helper()
			var deleted bool
			if err := tx.QueryRow(t.Context(), `SELECT niva.delete_visit(owner_id,patient_id,id,$2)
				FROM niva.visits WHERE id=$1`, v.ID, version).Scan(&deleted); err != nil {
				t.Fatal(err)
			}
			return deleted
		}
		if tryDelete(1) {
			t.Fatal("scoped deletion accepted an outdated version")
		}
		verifyVisitRows(tx, v.ID, 1, 1, 1)
		if !tryDelete(2) {
			t.Fatal("scoped deletion failed")
		}
		verifyVisitRows(tx, v.ID, 0, 0, 0)
		verifyVisitRows(tx, other.ID, 1, 0, 1)
	}()
	verifyVisitRows(db, v.ID, 1, 1, 1)
	if !bytes.Equal(check("GET", file, nil, 200, nil).Body.Bytes(), raw) {
		t.Fatal("rollback did not restore the original report")
	}
	var otherDraft draftRecord
	otherDraft.VisitID = other.ID
	otherDraft.Fields.Version = other.Version
	check("PUT", draft, otherDraft, 200, &otherDraft)
	check("DELETE", visit+"?version=2", nil, 200, nil)
	verifyVisitRows(db, v.ID, 0, 0, 0)
	check("DELETE", visit+"?version=2", nil, 404, nil)
	verifyVisitRows(db, other.ID, 1, 0, 1)
	verifyDraft(true)
	check("DELETE", fmt.Sprintf("%s?version=%d", draft, otherDraft.Version), nil, 200, nil)
	verifyDraft(false)
	if !bytes.Equal(check("GET", otherFile, nil, 200, nil).Body.Bytes(), otherRaw) {
		t.Fatal("deleting a visit changed another visit's report")
	}
	verifyTotals(1, 60)
	check("GET", file, nil, 404, nil)
	check("GET", visit+"/revisions", nil, 404, nil)
	p.Archived = true
	check("PUT", base, struct {
		patientFields
		UpdatedAt time.Time `json:"updatedAt"`
	}{p.patientFields, p.UpdatedAt}, 200, nil)
	check("PUT", draft, draftRecord{}, 409, nil)
	check("POST", base+"/visits", in, 409, nil)
	check("DELETE", otherVisit+"?version=1", nil, 409, nil)
	verifyVisitRows(db, other.ID, 1, 0, 1)
	verifyTotals(1, 60)
	check("POST", "logout", nil, 200, nil)
}
