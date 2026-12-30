package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strconv"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Opt in only with a disposable local consultation database. Never read DATABASE_URL.
func TestPatientDeleteHTTP(t *testing.T) {
	dsn := os.Getenv("NIVA_CONSULTATION_TEST_DB")
	if dsn == "" {
		t.Skip("set NIVA_CONSULTATION_TEST_DB for isolated PostgreSQL tests")
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil || cfg.ConnConfig.Host != "127.0.0.1" || cfg.ConnConfig.User != "niva_runtime" || len(cfg.ConnConfig.Fallbacks) > 0 || (cfg.ConnConfig.Port != 55449 && cfg.ConnConfig.Port != 55439) {
		t.Fatal("use the disposable test database only")
	}
	ctx := t.Context()
	db, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal("test connection failed")
	}
	defer db.Close()
	h := (&app{db: db}).handler(t.TempDir())
	var session *http.Cookie
	check := func(method, path string, body any, code int, out any) *httptest.ResponseRecorder {
		t.Helper()
		payload, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequest(method, "http://127.0.0.1/api/"+path, bytes.NewReader(payload))
		req.RemoteAddr = "127.0.0.1:12345"
		req.Header.Set("X-Niva", "1")
		if session != nil {
			req.AddCookie(session)
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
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
	check("DELETE", "patients/00000000-0000-0000-0000-000000000000", nil, 401, nil)
	var state struct{ Setup bool }
	check("GET", "session", nil, 200, &state)
	route := "login"
	if state.Setup {
		route = "setup"
	}
	session = check("POST", route, map[string]string{"email": "test-visit@example.test", "password": "Only a sample 50201!"}, 200, nil).Result().Cookies()[0]

	// Both patients share a phone and have a correction, attachment, open
	// correction draft, queued appointment and two reminders of their own.
	seed := func(name string) (patientRecord, draftRecord) {
		t.Helper()
		var p patientRecord
		check("POST", "patients", map[string]string{
			"name": name, "phone": "9000000001", "gender": "Unspecified", "dob": "1990-01-01",
			"photo": photoPrefix + base64.StdEncoding.EncodeToString(samplePhoto(t, 16, 16)),
		}, 201, &p)
		base := "patients/" + p.ID
		var v visitRecord
		in := consultationInput{
			draftFields: draftFields{visitFields: visitFields{VisitedOn: "2021-11-15", Complaint: "Sample", TotalCharge: "50", AmountPaid: "50", PaymentMethod: "Cash"}},
			Attachments: []visitUpload{{Name: "report.pdf", Data: "data:application/pdf;base64," + base64.StdEncoding.EncodeToString([]byte("%PDF-1.7\n%%EOF"))}},
		}
		check("POST", base+"/visits", in, 201, &v)
		in.Version, in.Notes, in.Attachments = v.Version, "Changed", nil
		check("PUT", base+"/visits/"+v.ID, in, 200, &v)
		d := draftRecord{VisitID: v.ID, Fields: draftFields{Version: v.Version}}
		check("PUT", base+"/draft", d, 200, &d)
		if _, err := db.Exec(ctx, `INSERT INTO niva.appointments(owner_id,patient_id,appointment_day,start_minute,duration,status,source)
			SELECT owner_id,id,current_date,600,15,'waiting','walk_in' FROM niva.patients WHERE id=$1`, p.ID); err != nil {
			t.Fatal(err)
		}
		if _, err := db.Exec(ctx, `INSERT INTO niva.reminders(owner_id,patient_id,recipient,due_at,follow_up,channel,status)
			SELECT p.owner_id,p.id,p.phone,now()+interval '1 day',current_date+2,r.channel,r.status FROM niva.patients p
			CROSS JOIN (VALUES ('sms','scheduled'),('whatsapp','accepted')) r(channel,status) WHERE p.id=$1`, p.ID); err != nil {
			t.Fatal(err)
		}
		return p, d
	}
	p, draft := seed("Deletion sample")
	other, _ := seed("Shared phone sample")
	var guestID string
	err = db.QueryRow(ctx, `INSERT INTO niva.appointments(owner_id,guest_name,guest_phone,appointment_day,start_minute,duration,status,source)
		SELECT owner_id,name,phone,current_date,600,15,'cancelled','online' FROM niva.patients WHERE id=$1 RETURNING id::text`, p.ID).Scan(&guestID)
	if err != nil {
		t.Fatal(err)
	}
	// Query the underlying tables directly so hidden and orphaned rows cannot pass.
	verify := func(id string, exists bool) {
		t.Helper()
		var got, want [8]int
		if exists {
			want = [8]int{1, 1, 1, 1, 1, 1, 1, 2}
		}
		err := db.QueryRow(ctx, `SELECT
			(SELECT count(*) FROM niva.patients WHERE id=$1),
			(SELECT count(*) FROM niva.patients WHERE id=$1 AND octet_length(photo)>0),
			(SELECT count(*) FROM niva.visits WHERE patient_id=$1),
			(SELECT count(*) FROM niva.visit_files WHERE patient_id=$1),
			(SELECT count(*) FROM niva.visit_revisions WHERE patient_id=$1),
			(SELECT count(*) FROM niva.visit_drafts WHERE patient_id=$1),
			(SELECT count(*) FROM niva.appointments WHERE patient_id=$1),
			(SELECT count(*) FROM niva.reminders WHERE patient_id=$1)`, id).
			Scan(&got[0], &got[1], &got[2], &got[3], &got[4], &got[5], &got[6], &got[7])
		if err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("stored patient, photo, visits, files, revisions, drafts, appointments, reminders: got %v, want %v", got, want)
		}
	}
	verify(p.ID, true)
	verify(other.ID, true)
	base := "patients/" + p.ID
	q := url.Values{}
	q.Set("updatedAt", p.UpdatedAt.Format(time.RFC3339Nano))
	q.Set("confirmation", fmt.Sprintf("NV-%04d", p.Number))
	q.Set("visitCount", "1")
	q.Set("visitVersions", "2")
	q.Set("draftVersion", strconv.FormatInt(draft.Version, 10))
	remove := func(code int) {
		t.Helper()
		check("DELETE", base+"?"+q.Encode(), nil, code, nil)
		verify(p.ID, true)
	}
	for _, tc := range []struct {
		key, value string
		code       int
	}{
		{"confirmation", "", 400},
		{"updatedAt", "invalid", 400},
		{"visitCount", "-1", 400},
		{"visitVersions", "", 400},
		{"draftVersion", "", 400},
		{"confirmation", fmt.Sprintf("NV-%04d", other.Number), 409},
		{"updatedAt", p.UpdatedAt.Add(-time.Second).Format(time.RFC3339Nano), 409},
		{"visitCount", "2", 409},
		{"visitVersions", "1", 409},
		{"draftVersion", "0", 409},
	} {
		original := q.Get(tc.key)
		if tc.value == "" {
			q.Del(tc.key)
		} else {
			q.Set(tc.key, tc.value)
		}
		remove(tc.code)
		q.Set(tc.key, original)
	}
	// A draft changed after the confirmation opened. Require a fresh snapshot.
	draft.Fields.Notes = "Another window"
	check("PUT", base+"/draft", draft, 200, &draft)
	remove(409)
	q.Set("draftVersion", strconv.FormatInt(draft.Version, 10))
	setStatus := func(status string) {
		t.Helper()
		tag, err := db.Exec(ctx, `UPDATE niva.reminders SET status=$2,updated_at=now() WHERE patient_id=$1 AND channel='sms'`, p.ID, status)
		if err != nil || tag.RowsAffected() != 1 {
			t.Fatalf("could not change reminder status: %v", err)
		}
	}
	setStatus("sending")
	remove(409)
	setStatus("scheduled")
	var result struct{ Deleted bool }
	check("DELETE", base+"?"+q.Encode(), nil, 200, &result)
	if !result.Deleted {
		t.Fatal("missing deletion confirmation")
	}
	verify(p.ID, false)
	verify(other.ID, true)
	check("GET", base, nil, 404, nil)
	check("GET", base+"/photo", nil, 404, nil)
	check("DELETE", base+"?"+q.Encode(), nil, 404, nil)
	var unlinked bool
	if err := db.QueryRow(ctx, "SELECT EXISTS(SELECT FROM niva.appointments WHERE id=$1 AND patient_id IS NULL)", guestID).Scan(&unlinked); err != nil || !unlinked {
		t.Fatalf("unlinked booking with shared phone must survive: %v", err)
	}
	check("POST", "logout", nil, 200, nil)
}
