package main

import (
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

func (a *app) deletePatient(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !recordUUID.MatchString(id) {
		recordError(w, pgx.ErrNoRows)
		return
	}
	q := r.URL.Query()
	for _, key := range []string{"updatedAt", "confirmation", "visitCount", "visitVersions", "draftVersion"} {
		if len(q[key]) != 1 || q.Get(key) == "" {
			problem(w, 400, "Confirm the patient ID and reload the profile if it changed.")
			return
		}
	}
	expected, err := time.Parse(time.RFC3339Nano, q.Get("updatedAt"))
	confirmation := q.Get("confirmation")
	number, numberErr := strconv.ParseInt(strings.TrimPrefix(confirmation, "NV-"), 10, 64)
	count, countErr := strconv.ParseInt(q.Get("visitCount"), 10, 64)
	versions, versionErr := strconv.ParseInt(q.Get("visitVersions"), 10, 64)
	draft, draftErr := strconv.ParseInt(q.Get("draftVersion"), 10, 64)
	if err != nil || expected.IsZero() || numberErr != nil || number <= 0 || fmt.Sprintf("NV-%04d", number) != confirmation ||
		countErr != nil || count < 0 || versionErr != nil || versions < 0 || draftErr != nil || draft < 0 {
		problem(w, 400, "Check the patient ID and profile version.")
		return
	}
	// One database statement locks the profile, checks the version the doctor
	// reviewed and removes all linked data plus records a metadata-only event.
	var result string
	err = a.db.QueryRow(r.Context(), `SELECT niva.delete_patient($1,$2,$3,$4,$5,$6,$7)`,
		clinicID(r), id, number, expected, count, versions, draft).Scan(&result)
	if err != nil {
		dbError(w, err)
		return
	}
	switch result {
	case "missing":
		recordError(w, pgx.ErrNoRows)
	case "changed":
		problem(w, 409, "Patient ID or records changed. Reload the profile and check the patient before deleting.")
	case "sending":
		problem(w, 409, "A reminder is being sent. Wait for delivery processing to finish and try again.")
	case "deleted":
		reply(w, 200, map[string]bool{"deleted": true})
	default:
		problem(w, 503, "Could not confirm patient deletion. Reload the profile.")
	}
}
