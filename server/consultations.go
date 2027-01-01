package main

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

func (a *app) registerConsultations(mux *http.ServeMux) {
	for pattern, fn := range map[string]http.HandlerFunc{
		"GET /api/consultation-assistant":                          a.consultationAssistant,
		"POST /api/consultation-assistant":                         a.consultationAssistant,
		"PUT /api/patients/{id}/visits/{visit}":                    a.addVisit,
		"GET /api/patients/{id}/visits/{visit}/revisions":          a.visitRevisions,
		"GET /api/patients/{id}/visits/{visit}/attachments/{file}": a.visitFile,
		"GET /api/patients/{id}/draft":                             a.visitDraft,
		"PUT /api/patients/{id}/draft":                             a.visitDraft,
		"DELETE /api/patients/{id}/draft":                          a.visitDraft,
		"GET /api/consultation-tools":                              a.consultationTools,
		"POST /api/consultation-tools":                             a.consultationTools,
		"DELETE /api/consultation-tools/{id}":                      a.consultationTools,
	} {
		mux.HandleFunc(pattern, a.protect(fn))
	}
}

// Convert already validated currency strings exactly. The largest legal amount fits in int64.
func paise(amount string) int64 {
	whole, fractional, _ := strings.Cut(amount, ".")
	n, _ := strconv.ParseInt(whole+(fractional + "00")[:2], 10, 64)
	return n
}

func (v *visitFields) validatePayment() string {
	if v.AmountPaid == "" {
		if v.PaymentMethod != "" {
			return "Enter the amount paid or clear the payment method."
		}
		return ""
	}
	if !visitCharge.MatchString(v.AmountPaid) || v.TotalCharge == "" || paise(v.AmountPaid) > paise(v.TotalCharge) {
		return "Enter an amount between zero and the total charge, with up to two decimal places."
	}
	if paise(v.AmountPaid) == 0 {
		v.PaymentMethod = ""
		return ""
	}
	switch v.PaymentMethod {
	case "Cash", "UPI", "Card", "Bank transfer":
		return ""
	default:
		return "Select a payment method."
	}
}

var (
	errDraftChanged = errors.New("The draft changed in another window. Reload the patient before continuing.")
	errVisitChanged = errors.New("This visit changed or was deleted. Reload the patient to review the current version.")
	errDraftOpen    = errors.New("draft is open")
)

const visitSelect = `
SELECT v.id::text,to_char(v.visited_on,'YYYY-MM-DD'),v.complaint,v.diagnosis,v.treatment,v.advice,v.notes,
 coalesce(v.updated_at,v.created_at),coalesce(v.total_charge::text,''),coalesce(to_char(v.follow_up,'YYYY-MM-DD'),''),
 coalesce(v.amount_paid::text,''),v.payment_method,v.version,
 coalesce((SELECT jsonb_agg(jsonb_build_object('id',f.id,'name',f.name) ORDER BY f.created_at,f.id)
 FROM niva.visit_files f WHERE f.owner_id=v.owner_id AND f.patient_id=v.patient_id AND f.visit_id=v.id),'[]'::jsonb)
FROM niva.visits v WHERE v.deleted_at IS NULL AND v.owner_id=$1 AND v.patient_id=$2`

func scanVisit(row pgx.Row) (v visitRecord, err error) {
	err = row.Scan(&v.ID, &v.VisitedOn, &v.Complaint, &v.Diagnosis, &v.Treatment, &v.Advice, &v.Notes, &v.CreatedAt, &v.TotalCharge, &v.FollowUp, &v.AmountPaid, &v.PaymentMethod, &v.Version, &v.Attachments)
	return
}

// All writes to drafts, visits, demographics and archive status serialize per patient.
func lockConsultationPatient(ctx context.Context, tx pgx.Tx, owner, patient string) (dob string, err error) {
	var archived bool
	err = tx.QueryRow(ctx, `SELECT archived,to_char(dob,'YYYY-MM-DD') FROM niva.patients
WHERE owner_id=$1 AND id=$2 FOR UPDATE`, owner, patient).Scan(&archived, &dob)
	if err == nil && archived {
		err = errPatientArchived
	}
	return
}

type draftFields struct {
	visitFields
	Version int `json:"version"`
}
type consultationInput struct {
	draftFields
	DraftVersion int64         `json:"draftVersion"`
	Attachments  []visitUpload `json:"attachments"`
}

func (a *app) addVisit(w http.ResponseWriter, r *http.Request) {
	id, visitID := r.PathValue("id"), r.PathValue("visit")
	if !recordUUID.MatchString(id) || (visitID != "" && !recordUUID.MatchString(visitID)) {
		recordError(w, pgx.ErrNoRows)
		return
	}
	var in consultationInput
	if !readJSONLimit(w, r, &in, 8<<20) {
		return
	}
	if msg := in.validate(time.Now()); msg != "" {
		problem(w, 400, msg)
		return
	}
	if (visitID != "" && in.Version < 1) || (visitID == "" && in.Version != 0) || in.DraftVersion < 0 {
		problem(w, 400, "Check the visit version and try again.")
		return
	}
	if err := validateUploads(in.Attachments); err != nil {
		problem(w, 400, err.Error())
		return
	}

	ctx, owner := r.Context(), clinicID(r)
	status, action := 201, "visit.create"
	var saved visitRecord
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		dob, err := lockConsultationPatient(ctx, tx, owner, id)
		if err != nil {
			return err
		}
		if in.VisitedOn < dob {
			return errVisitBeforeBirth
		}
		if err = checkDraft(ctx, tx, owner, id, visitID, in.DraftVersion); err != nil {
			return err
		}
		args := []any{owner, id, in.VisitedOn, in.Complaint, in.Diagnosis, in.Treatment, in.Advice, in.Notes, in.TotalCharge, in.FollowUp, in.AmountPaid, in.PaymentMethod}
		if visitID == "" {
			err = tx.QueryRow(ctx, `
INSERT INTO niva.visits(owner_id,patient_id,visited_on,complaint,diagnosis,treatment,advice,notes,total_charge,follow_up,amount_paid,payment_method)
VALUES($1,$2,$3::text::date,$4,$5,$6,$7,$8,nullif($9::text,'')::numeric,nullif($10::text,'')::date,nullif($11::text,'')::numeric,$12) RETURNING id::text`, args...).Scan(&visitID)
			if err != nil {
				return err
			}
		} else {
			status, action = 200, "visit.correct"
			old, err := scanVisit(tx.QueryRow(ctx, visitSelect+` AND v.id=$3 FOR UPDATE OF v`, owner, id, visitID))
			if errors.Is(err, pgx.ErrNoRows) || (err == nil && old.Version != in.Version) {
				return errVisitChanged
			}
			if err != nil {
				return err
			}
			_, err = tx.Exec(ctx, `INSERT INTO niva.visit_revisions(owner_id,patient_id,visit_id,version,snapshot) VALUES ($1,$2,$3,$4,$5)`, owner, id, visitID, old.Version, old)
			if err != nil {
				return err
			}
			// The diagnosis control is no longer shown. Keep the original legacy value.
			args[4] = old.Diagnosis
			_, err = tx.Exec(ctx, `UPDATE niva.visits SET visited_on=$3::text::date,complaint=$4,diagnosis=$5,treatment=$6,advice=$7,notes=$8,
total_charge=nullif($9::text,'')::numeric,follow_up=nullif($10::text,'')::date,amount_paid=nullif($11::text,'')::numeric,
payment_method=$12,version=version+1,updated_at=clock_timestamp() WHERE owner_id=$1 AND patient_id=$2 AND id=$13`, append(args, visitID)...)
			if err != nil {
				return err
			}
		}
		for _, file := range in.Attachments {
			_, err = tx.Exec(ctx, `INSERT INTO niva.visit_files(owner_id,patient_id,visit_id,name,data) VALUES ($1,$2,$3,$4,$5)`, owner, id, visitID, file.Name, file.bytes)
			if err != nil {
				return err
			}
		}
		if in.DraftVersion != 0 {
			_, err = tx.Exec(ctx, `DELETE FROM niva.visit_drafts WHERE owner_id=$1 AND patient_id=$2 AND version=$3`, owner, id, in.DraftVersion)
			if err != nil {
				return err
			}
		}
		saved, err = scanVisit(tx.QueryRow(ctx, visitSelect+` AND v.id=$3`, owner, id, visitID))
		if err != nil {
			return err
		}
		return audit(ctx, tx, owner, action, visitID)
	})
	if err != nil {
		recordError(w, err)
		return
	}
	reply(w, status, saved)
}

func (a *app) visitRevisions(w http.ResponseWriter, r *http.Request) {
	id, visitID := r.PathValue("id"), r.PathValue("visit")
	if !recordUUID.MatchString(id) || !recordUUID.MatchString(visitID) {
		problem(w, 404, "Visit not found.")
		return
	}
	var prior []visitRecord
	err := a.db.QueryRow(r.Context(), `SELECT coalesce((SELECT jsonb_agg(rv.snapshot ORDER BY rv.version DESC)
FROM niva.visit_revisions rv WHERE rv.owner_id=v.owner_id AND rv.patient_id=v.patient_id AND rv.visit_id=v.id),'[]'::jsonb)
FROM niva.visits v WHERE v.owner_id=$1 AND v.patient_id=$2 AND v.id=$3 AND v.deleted_at IS NULL`, clinicID(r), id, visitID).Scan(&prior)
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, prior)
}
