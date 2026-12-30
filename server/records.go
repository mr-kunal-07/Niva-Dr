package main

import (
	"errors"
	"net/http"
	"net/mail"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
)

type patientFields struct {
	Name            string `json:"name"`
	DOB             string `json:"dob"`
	Gender          string `json:"gender"`
	Phone           string `json:"phone"`
	Email           string `json:"email"`
	Address         string `json:"address"`
	BloodGroup      string `json:"bloodGroup"`
	Conditions      string `json:"conditions"`
	Allergies       string `json:"allergies"`
	Treatments      string `json:"treatments"`
	SMSConsent      bool   `json:"smsConsent"`
	WhatsAppConsent bool   `json:"whatsappConsent"`
	Archived        bool   `json:"archived"`
}

type patientRecord struct {
	patientFields
	ID         string    `json:"id"`
	Number     int64     `json:"number"`
	CreatedAt  time.Time `json:"createdAt"`
	UpdatedAt  time.Time `json:"updatedAt"`
	VisitCount int64     `json:"visitCount"`
	LastVisit  string    `json:"lastVisit"`
	HasPhoto   bool      `json:"hasPhoto"`
}

type visitFields struct {
	VisitedOn     string `json:"visitedOn"`
	Complaint     string `json:"complaint"`
	Diagnosis     string `json:"diagnosis"`
	Treatment     string `json:"treatment"`
	Advice        string `json:"advice"`
	Notes         string `json:"notes"`
	TotalCharge   string `json:"totalCharge"`
	FollowUp      string `json:"followUp"`
	AmountPaid    string `json:"amountPaid"`
	PaymentMethod string `json:"paymentMethod"`
}

type visitRecord struct {
	visitFields
	ID          string     `json:"id"`
	CreatedAt   time.Time  `json:"createdAt"`
	Version     int        `json:"version"`
	Attachments []fileInfo `json:"attachments"`
}

var (
	visitCharge      = regexp.MustCompile(`^[0-9]{1,10}([.][0-9]{1,2})?$`)
	recordUUID       = regexp.MustCompile(`(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
	recordPhone      = regexp.MustCompile(`^\+[1-9][0-9]{7,14}$`)
	localPhone       = regexp.MustCompile(`^(?:91)?([0-9]{10})$`)
	recordNumber     = regexp.MustCompile(`(?i)^(?:nv-?)?0*([0-9]+)$`)
	stripPhoneFormat = strings.NewReplacer(" ", "", "-", "", "(", "", ")", "")
)

func cleanRecordText(max int, values ...*string) bool {
	for _, value := range values {
		*value = strings.TrimSpace(*value)
		if strings.ContainsRune(*value, 0) || utf8.RuneCountInString(*value) > max {
			return false
		}
	}
	return true
}

func validRecordDate(s string, now time.Time) bool {
	_, err := time.Parse(time.DateOnly, s)
	return err == nil && s >= "1900-01-01" && s <= now.In(ist).Format(time.DateOnly)
}

func (p *patientFields) validate(now time.Time) string {
	if !cleanRecordText(120, &p.Name) || p.Name == "" || strings.ContainsAny(p.Name, "\r\n") {
		return "Enter a name of up to 120 characters."
	}
	if !validRecordDate(p.DOB, now) {
		return "Enter a valid birth date between 1900 and today."
	}
	switch p.Gender {
	case "Female", "Male", "Other", "Unspecified":
	default:
		return "Select a valid gender."
	}
	p.Phone = stripPhoneFormat.Replace(strings.TrimSpace(p.Phone))
	if match := localPhone.FindStringSubmatch(p.Phone); match != nil {
		p.Phone = "+91" + match[1]
	}
	if !recordPhone.MatchString(p.Phone) {
		return "Enter a 10-digit Indian number or an international number with country code."
	}
	p.Email = strings.TrimSpace(p.Email)
	if p.Email != "" {
		addr, err := mail.ParseAddress(p.Email)
		if err != nil || addr.Address != p.Email || len(p.Email) > 254 {
			return "Enter a valid email address."
		}
	}
	switch p.BloodGroup {
	case "", "A+", "A-", "B+", "B-", "AB+", "AB-", "O+", "O-":
	default:
		return "Select a valid blood group."
	}
	if !cleanRecordText(1000, &p.Address) {
		return "Enter an address of up to 1,000 characters."
	}
	if !cleanRecordText(4000, &p.Conditions, &p.Allergies, &p.Treatments) {
		return "Each medical history field may contain up to 4,000 characters."
	}
	return ""
}

func (v *visitFields) validate(now time.Time) string {
	if v.FollowUp != "" {
		if _, err := time.Parse(time.DateOnly, v.FollowUp); err != nil || v.FollowUp < v.VisitedOn {
			return "Choose a follow-up date on or after the visit."
		}
	}
	if v.TotalCharge != "" && !visitCharge.MatchString(v.TotalCharge) {
		return "Enter a non-negative total charge in rupees with up to two decimal places."
	}
	if msg := v.validatePayment(); msg != "" {
		return msg
	}
	if !validRecordDate(v.VisitedOn, now) {
		return "Enter a valid visit date no later than today."
	}
	if !cleanRecordText(4000, &v.Complaint, &v.Diagnosis, &v.Treatment, &v.Advice, &v.Notes) {
		return "Each visit field may contain up to 4,000 characters."
	}
	if v.Complaint == "" {
		return "Enter the reason for the visit."
	}
	return ""
}

const patientSelect = `
	SELECT p.id::text,p.number,p.name,to_char(p.dob,'YYYY-MM-DD'),p.gender,p.phone,p.email,p.address,
	       p.blood_group,p.conditions,p.allergies,p.treatments,p.sms_consent,p.whatsapp_consent,
	       p.archived,p.created_at,p.updated_at,stats.visits,coalesce(to_char(stats.latest,'YYYY-MM-DD'),''),
	       p.photo IS NOT NULL
	FROM niva.patients p
	LEFT JOIN LATERAL (
		SELECT count(*) AS visits,max(visited_on) AS latest
		FROM niva.visits WHERE deleted_at IS NULL AND owner_id=p.owner_id AND patient_id=p.id
	) stats ON true
	WHERE p.owner_id=$1 `

func scanPatient(row pgx.Row) (p patientRecord, err error) {
	err = row.Scan(&p.ID, &p.Number, &p.Name, &p.DOB, &p.Gender, &p.Phone, &p.Email, &p.Address,
		&p.BloodGroup, &p.Conditions, &p.Allergies, &p.Treatments, &p.SMSConsent, &p.WhatsAppConsent,
		&p.Archived, &p.CreatedAt, &p.UpdatedAt, &p.VisitCount, &p.LastVisit, &p.HasPhoto)
	return
}

func collectPatients(rows pgx.Rows) ([]patientRecord, error) {
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (patientRecord, error) {
		return scanPatient(row)
	})
}

func recordPagination(s string, fallback, max int) (int, bool) {
	if s == "" {
		return fallback, true
	}
	val, err := strconv.Atoi(s)
	return val, err == nil && val > 0 && val <= max
}

// Match literal substrings. A shared phone number can match more than one patient.
const recordFilter = ` AND p.archived=$2 AND (
	$3::text='' OR strpos(lower(p.name),lower($3))>0 OR
	($4::text<>'' AND strpos(p.phone,$4)>0) OR p.number::text=$5
)`

func (a *app) patients(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodPost {
		a.savePatient(w, r, "")
		return
	}
	params := r.URL.Query()
	page, validPage := recordPagination(params.Get("page"), 1, 1_000_000)
	limit, validLimit := recordPagination(params.Get("limit"), 12, 100)
	archived := params.Get("archived")
	q := params.Get("q")
	if !validPage || !validLimit || !cleanRecordText(120, &q) ||
		(archived != "" && archived != "true" && archived != "false") {
		problem(w, 400, "Invalid search or pagination options.")
		return
	}
	number := ""
	if match := recordNumber.FindStringSubmatch(q); match != nil {
		number = match[1]
	}
	args := []any{clinicID(r), archived == "true", q, stripPhoneFormat.Replace(q), number}
	batch := &pgx.Batch{}
	batch.Queue(`SELECT count(*) FROM niva.patients p WHERE p.owner_id=$1`+recordFilter, args...)
	batch.Queue(patientSelect+recordFilter+` ORDER BY p.created_at DESC,p.id DESC LIMIT $6 OFFSET $7`,
		append(args, limit, (page-1)*limit)...)
	result := a.db.SendBatch(r.Context(), batch)
	defer result.Close()
	var total int64
	if err := result.QueryRow().Scan(&total); err != nil {
		dbError(w, err)
		return
	}
	rows, err := result.Query()
	if err != nil {
		dbError(w, err)
		return
	}
	patients, err := collectPatients(rows)
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, map[string]any{"patients": patients, "total": total})
}

func recordError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		problem(w, 404, "Patient not found.")
	case errors.Is(err, errPatientChanged):
		problem(w, 409, "This patient was updated elsewhere. Reload the profile and try again.")
	case errors.Is(err, errDraftChanged), errors.Is(err, errVisitChanged):
		problem(w, 409, err.Error())
	case errors.Is(err, errPatientArchived):
		problem(w, 409, "Restore this patient before recording a visit.")
	case errors.Is(err, errVisitBeforeBirth):
		problem(w, 400, "The date of birth must be on or before the first visit.")
	default:
		dbError(w, err)
	}
}

func (a *app) patient(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !recordUUID.MatchString(id) {
		recordError(w, pgx.ErrNoRows)
		return
	}
	if r.Method == http.MethodPut {
		a.savePatient(w, r, id)
		return
	}
	batch := &pgx.Batch{}
	owner := clinicID(r)
	batch.Queue(patientSelect+` AND p.id=$2`, owner, id)
	batch.Queue(visitSelect+` ORDER BY v.visited_on DESC,v.created_at DESC,v.id DESC`, owner, id)
	result := a.db.SendBatch(r.Context(), batch)
	defer result.Close()
	p, err := scanPatient(result.QueryRow())
	if err != nil {
		recordError(w, err)
		return
	}
	rows, err := result.Query()
	if err != nil {
		dbError(w, err)
		return
	}
	visits, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (v visitRecord, err error) {
		return scanVisit(row)
	})
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, map[string]any{"patient": p, "visits": visits})
}

var (
	errPatientChanged   = errors.New("patient changed")
	errPatientArchived  = errors.New("patient archived")
	errVisitBeforeBirth = errors.New("visit before birth")
)

func (a *app) savePatient(w http.ResponseWriter, r *http.Request, id string) {
	var in struct {
		patientFields
		UpdatedAt time.Time `json:"updatedAt"`
		Photo     *string   `json:"photo"`
	}
	// Only this endpoint accepts base64 photo data alongside the form fields.
	if !readJSONLimit(w, r, &in, 1<<20) {
		return
	}
	if msg := in.validate(time.Now()); msg != "" {
		problem(w, 400, msg)
		return
	}
	if id != "" && in.UpdatedAt.IsZero() {
		problem(w, 400, "Include the original updatedAt date.")
		return
	}
	// Omitted keeps the current photo on edits. An explicit empty string clears it.
	var photo []byte
	if in.Photo != nil && *in.Photo != "" {
		var err error
		photo, err = normalizePatientPhoto(*in.Photo)
		if err != nil {
			problem(w, 400, err.Error())
			return
		}
	}
	ctx, owner := r.Context(), clinicID(r)
	var saved patientRecord
	status, action := 201, "patient.create"
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		args := []any{owner, in.Name, in.DOB, in.Gender, in.Phone, in.Email, in.Address,
			in.BloodGroup, in.Conditions, in.Allergies, in.Treatments, in.SMSConsent, in.WhatsAppConsent, in.Archived, photo}
		if id == "" {
			if err := tx.QueryRow(ctx, `
				INSERT INTO niva.patients(owner_id,name,dob,gender,phone,email,address,blood_group,
					conditions,allergies,treatments,sms_consent,whatsapp_consent,archived,photo)
				VALUES ($1,$2,$3::text::date,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15) RETURNING id::text`,
				args...).Scan(&id); err != nil {
				return err
			}
		} else {
			status, action = 200, "patient.update"
			var oldPhone string
			var previous time.Time
			var archived bool
			if err := tx.QueryRow(ctx, `SELECT phone,updated_at,archived FROM niva.patients
				WHERE owner_id=$1 AND id=$2 FOR UPDATE`, owner, id).Scan(&oldPhone, &previous, &archived); err != nil {
				return err
			}
			if !previous.Equal(in.UpdatedAt) {
				return errPatientChanged
			}
			if archived != in.Archived {
				action = "patient.restore"
				if in.Archived {
					action = "patient.archive"
				}
			}
			cmd, err := tx.Exec(ctx, `
				UPDATE niva.patients SET name=$2,dob=$3::text::date,gender=$4,phone=$5,email=$6,address=$7,
					blood_group=$8,conditions=$9,allergies=$10,treatments=$11,sms_consent=$12,
					whatsapp_consent=$13,archived=$14,updated_at=clock_timestamp(),
					photo=CASE WHEN $16 THEN $15::bytea ELSE photo END
				WHERE owner_id=$1 AND id=$17 AND NOT EXISTS (
					SELECT 1 FROM niva.visits WHERE deleted_at IS NULL AND owner_id=$1 AND patient_id=$17 AND visited_on<$3::text::date
				)`, append(args, in.Photo != nil, id)...)
			if err != nil {
				return err
			}
			if cmd.RowsAffected() == 0 {
				return errVisitBeforeBirth
			}
			if in.Archived && !archived {
				if err := cancelPatientAppointments(ctx, tx, owner, id); err != nil {
					return err
				}
			}
			// A new number needs its own reminders, even with renewed consent.
			_, err = tx.Exec(ctx, `
				UPDATE niva.reminders SET status='cancelled',updated_at=now() WHERE owner_id=$1 AND patient_id=$2
					AND status='scheduled' AND ($3 OR (channel='sms' AND NOT $4)
						OR (channel='whatsapp' AND NOT $5))`,
				owner, id, oldPhone != in.Phone || in.Archived, in.SMSConsent, in.WhatsAppConsent)
			if err != nil {
				return err
			}
		}
		if err := audit(ctx, tx, owner, action, id); err != nil {
			return err
		}
		var err error
		saved, err = scanPatient(tx.QueryRow(ctx, patientSelect+` AND p.id=$2`, owner, id))
		return err
	})
	if err != nil {
		recordError(w, err)
		return
	}
	reply(w, status, saved)
}

func (a *app) deleteVisit(w http.ResponseWriter, r *http.Request) {
	id, visit := r.PathValue("id"), r.PathValue("visit")
	if !recordUUID.MatchString(id) || !recordUUID.MatchString(visit) {
		problem(w, 404, "Visit not found.")
		return
	}
	version, ok := recordPagination(r.URL.Query().Get("version"), 0, 2147483647)
	if !ok || version == 0 || len(r.URL.Query()["version"]) != 1 {
		problem(w, 400, "Check the visit version.")
		return
	}
	ctx, owner := r.Context(), clinicID(r)
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		if _, err := lockConsultationPatient(ctx, tx, owner, id); err != nil {
			return err
		}
		var editing bool
		if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT FROM niva.visit_drafts WHERE owner_id=$1 AND patient_id=$2 AND visit_id=$3)`, owner, id, visit).Scan(&editing); err != nil {
			return err
		}
		if editing {
			return errDraftOpen
		}
		var actual int
		if err := tx.QueryRow(ctx, `SELECT version FROM niva.visits WHERE owner_id=$1 AND patient_id=$2 AND id=$3 AND deleted_at IS NULL`, owner, id, visit).Scan(&actual); err != nil {
			return err
		}
		if version != actual {
			return errVisitChanged
		}
		// The scoped database function also deletes reports and revisions and
		// records the audit event. Nothing is committed on a partial failure.
		var deleted bool
		if err := tx.QueryRow(ctx, `SELECT niva.delete_visit($1,$2,$3,$4)`, owner, id, visit, version).Scan(&deleted); err != nil {
			return err
		}
		if !deleted {
			return errVisitChanged
		}
		return nil
	})
	if errors.Is(err, pgx.ErrNoRows) {
		problem(w, 404, "Visit not available. Refresh the patient profile.")
		return
	}
	if errors.Is(err, errDraftOpen) {
		problem(w, 409, "Finish or discard the draft correction before deleting this visit.")
		return
	}
	if err != nil {
		recordError(w, err)
		return
	}
	reply(w, 200, map[string]bool{"deleted": true})
}
