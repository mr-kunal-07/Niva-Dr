package main

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
)

type draftRecord struct {
	Version   int64       `json:"version"`
	VisitID   string      `json:"visitId"`
	Fields    draftFields `json:"fields"`
	UpdatedAt *time.Time  `json:"updatedAt"`
}

// Drafts are incomplete by design. Only bound the payload and check the
// target version here. Validate dates, money and required fields at signing.
func (d draftRecord) valid() bool {
	if d.Version < 0 || (d.VisitID != "" && (!recordUUID.MatchString(d.VisitID) || d.Fields.Version < 1)) || (d.VisitID == "" && d.Fields.Version != 0) {
		return false
	}
	f := d.Fields
	for _, s := range []string{f.VisitedOn, f.FollowUp, f.TotalCharge, f.AmountPaid, f.PaymentMethod} {
		if strings.ContainsRune(s, 0) || len(s) > 80 {
			return false
		}
	}
	for _, s := range []string{f.Complaint, f.Treatment, f.Advice, f.Notes, f.Diagnosis} {
		if strings.ContainsRune(s, 0) || utf8.RuneCountInString(s) > 4000 {
			return false
		}
	}
	return true
}

// The caller holds the patient row lock. Draft versions use a sequence so a
// stale browser cannot overwrite a replacement draft after save or discard.
func checkDraft(ctx context.Context, tx pgx.Tx, owner, id, visit string, version int64) error {
	var current int64
	var currentVisit string
	err := tx.QueryRow(ctx, `SELECT version,coalesce(visit_id::text,'') FROM niva.visit_drafts WHERE owner_id=$1 AND patient_id=$2`, owner, id).Scan(&current, &currentVisit)
	if errors.Is(err, pgx.ErrNoRows) {
		if version == 0 {
			return nil
		}
		return errDraftChanged
	}
	if err != nil {
		return err
	}
	if current != version || !strings.EqualFold(currentVisit, visit) {
		return errDraftChanged
	}
	return nil
}

func (a *app) visitDraft(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !recordUUID.MatchString(id) {
		recordError(w, pgx.ErrNoRows)
		return
	}
	owner, ctx := clinicID(r), r.Context()
	var d draftRecord
	if r.Method == http.MethodGet {
		err := a.db.QueryRow(ctx, `SELECT coalesce(d.version,0),coalesce(d.visit_id::text,''),coalesce(d.fields,'{}'::jsonb),d.updated_at
FROM niva.patients p LEFT JOIN niva.visit_drafts d ON d.patient_id=p.id AND d.owner_id=p.owner_id
WHERE p.owner_id=$1 AND p.id=$2`, owner, id).Scan(&d.Version, &d.VisitID, &d.Fields, &d.UpdatedAt)
		if err != nil {
			recordError(w, err)
			return
		}
		reply(w, 200, d)
		return
	}
	if r.Method == http.MethodPut {
		if !readJSONLimit(w, r, &d, 160<<10) {
			return
		}
		if !d.valid() {
			problem(w, 400, "Check the draft fields and visit version.")
			return
		}
	} else {
		version, err := strconv.ParseInt(r.URL.Query().Get("version"), 10, 64)
		if err != nil || version < 1 {
			problem(w, 400, "Include the draft version.")
			return
		}
		d.Version = version
	}
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		if _, err := lockConsultationPatient(ctx, tx, owner, id); err != nil {
			return err
		}
		if r.Method == http.MethodDelete {
			tag, err := tx.Exec(ctx, `DELETE FROM niva.visit_drafts WHERE owner_id=$1 AND patient_id=$2 AND version=$3`, owner, id, d.Version)
			if err != nil {
				return err
			}
			if tag.RowsAffected() != 1 {
				return errDraftChanged
			}
			d = draftRecord{}
			return audit(ctx, tx, owner, "draft.discard", id)
		}
		if err := checkDraft(ctx, tx, owner, id, d.VisitID, d.Version); err != nil {
			return err
		}
		if d.VisitID != "" {
			var current bool
			err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT FROM niva.visits WHERE owner_id=$1 AND patient_id=$2 AND id=$3 AND version=$4 AND deleted_at IS NULL)`, owner, id, d.VisitID, d.Fields.Version).Scan(&current)
			if err != nil {
				return err
			}
			if !current {
				return errVisitChanged
			}
		}
		return tx.QueryRow(ctx, `INSERT INTO niva.visit_drafts(owner_id,patient_id,visit_id,fields)
VALUES($1,$2,nullif($3::text,'')::uuid,$4)
ON CONFLICT (owner_id,patient_id) DO UPDATE SET fields=excluded.fields,version=excluded.version,updated_at=clock_timestamp()
RETURNING version,updated_at`, owner, id, d.VisitID, d.Fields).Scan(&d.Version, &d.UpdatedAt)
	})
	if err != nil {
		recordError(w, err)
		return
	}
	reply(w, 200, d)
}
