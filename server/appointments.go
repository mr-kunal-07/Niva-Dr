package main

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"
	"unicode"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

func (a *app) registerAppointments(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/appointments", a.protect(a.appointmentCalendar))
	mux.HandleFunc("POST /api/appointments", a.protect(a.createAppointment))
	mux.HandleFunc("PATCH /api/appointments/{id}", a.protect(a.changeAppointment))
	mux.HandleFunc("GET /api/appointments/settings", a.protect(a.appointmentSettings))
	mux.HandleFunc("PUT /api/appointments/settings", a.protect(a.appointmentSettings))
	mux.HandleFunc("GET /api/appointments/slots", a.protect(a.appointmentSlots))
	// Public routes are deliberately separate. Neither returns appointment
	// details, nor do they look up existing patients from a supplied phone.
	mux.HandleFunc("GET /api/book/{token}", a.appointmentSlots)
	// Bound attempts for this single clinic even behind an untrusted proxy.
	limits := new(loginLimits)
	mux.HandleFunc("POST /api/book/{token}", func(w http.ResponseWriter, r *http.Request) {
		if !limits.accept() {
			problem(w, 429, "Please wait a minute before booking again.")
			return
		}
		a.createAppointment(w, r)
	})
}

type invalidBooking string

func (e invalidBooking) Error() string { return string(e) }

type bookingConflict string

func (e bookingConflict) Error() string { return string(e) }

func sendBooking(w http.ResponseWriter, result any, err error) {
	var invalid invalidBooking
	var conflict bookingConflict
	var pg *pgconn.PgError
	switch {
	case err == nil:
		reply(w, 200, result)
	case errors.As(err, &invalid):
		problem(w, 400, invalid.Error())
	case errors.As(err, &conflict):
		problem(w, 409, conflict.Error())
	case errors.Is(err, pgx.ErrNoRows):
		problem(w, 404, "This booking, patient or link is no longer available.")
	case errors.As(err, &pg) && pg.Code == "23505":
		if pg.ConstraintName == "present_once" {
			problem(w, 409, "This patient has already joined the queue for that date.")
		} else {
			problem(w, 409, "That time is no longer available. Choose another slot.")
		}
	default:
		dbError(w, err)
	}
}

type appointment struct {
	ID              string `json:"id"`
	PatientID       string `json:"patientId"`
	Number          int64  `json:"number"`
	Name            string `json:"name"`
	Phone           string `json:"phone"`
	WhatsAppConsent bool   `json:"whatsappConsent"`
	Date            string `json:"date"`
	Time            string `json:"time"`
	Duration        int    `json:"duration"`
	Reason          string `json:"reason"`
	Source          string `json:"source"`
	Status          string `json:"status"`
	Version         int64  `json:"version"`
	Confirmation    string `json:"confirmation,omitempty"`
}

const selectAppointment = `SELECT a.id::text,coalesce(p.id::text,''),coalesce(p.number,0),
 coalesce(p.name,a.guest_name),coalesce(p.phone,a.guest_phone),coalesce(p.whatsapp_consent,false),
 to_char(a.appointment_day,'YYYY-MM-DD'),a.start_minute,a.duration,a.reason,a.source,a.status,a.version
 FROM niva.appointments a LEFT JOIN niva.patients p ON p.owner_id=a.owner_id AND p.id=a.patient_id
 WHERE a.owner_id=$1 `

func readAppointment(row pgx.Row) (out appointment, err error) {
	var start int
	err = row.Scan(&out.ID, &out.PatientID, &out.Number, &out.Name, &out.Phone, &out.WhatsAppConsent, &out.Date, &start, &out.Duration, &out.Reason, &out.Source, &out.Status, &out.Version)
	out.Time = appointmentTime(start)
	return
}

func (a *app) appointmentCalendar(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	first, e1 := calendarDay(q.Get("from"))
	last, e2 := calendarDay(q.Get("to"))
	if e1 != nil || e2 != nil || last.Before(first) || !last.Before(first.AddDate(0, 0, 62)) {
		problem(w, 400, "Choose a date range of up to 62 days.")
		return
	}
	rows, err := a.db.Query(r.Context(), selectAppointment+`AND a.appointment_day BETWEEN $2::text::date AND $3::text::date
 ORDER BY a.appointment_day,a.start_minute,a.created_at,a.id`, clinicID(r), q.Get("from"), q.Get("to"))
	if err != nil {
		dbError(w, err)
		return
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (appointment, error) { return readAppointment(row) })
	sendBooking(w, map[string]any{"appointments": items}, err)
}

// Hold a patient lock until commit so archiving and joining the queue cannot race.
func requireActivePatient(ctx context.Context, tx pgx.Tx, owner, id string) error {
	if !recordUUID.MatchString(id) {
		return invalidBooking("Choose a registered patient.")
	}
	var ok bool
	return tx.QueryRow(ctx, "SELECT true FROM niva.patients WHERE owner_id=$1 AND id=$2 AND NOT archived FOR SHARE", owner, id).Scan(&ok)
}

type bookingRequest struct {
	Date      string `json:"date"`
	Time      string `json:"time"`
	PatientID string `json:"patientId"`
	WalkIn    bool   `json:"walkIn"`
	Reason    string `json:"reason"`
	Name      string `json:"name"`
	Phone     string `json:"phone"`
}

func (in *bookingRequest) validate(public bool) error {
	if !public {
		if in.Name != "" || in.Phone != "" || !recordUUID.MatchString(in.PatientID) {
			return invalidBooking("Choose a registered patient.")
		}
		if !cleanRecordText(500, &in.Reason) {
			return invalidBooking("Use up to 500 characters for the reason.")
		}
		return nil
	}
	if in.PatientID != "" || in.WalkIn || in.Reason != "" {
		return invalidBooking("Use your name, phone number and a time slot.")
	}
	if !cleanRecordText(120, &in.Name) || in.Name == "" || strings.IndexFunc(in.Name, unicode.IsControl) != -1 {
		return invalidBooking("Enter your name in one line, up to 120 characters.")
	}
	in.Phone = stripPhoneFormat.Replace(strings.TrimSpace(in.Phone))
	if match := localPhone.FindStringSubmatch(in.Phone); match != nil {
		in.Phone = "+91" + match[1]
	}
	if !recordPhone.MatchString(in.Phone) || (strings.HasPrefix(in.Phone, "+91") && len(in.Phone) != 13) {
		return invalidBooking("Enter a 10-digit Indian number or include your country code.")
	}
	return nil
}

func (a *app) createAppointment(w http.ResponseWriter, r *http.Request) {
	ctx, token := r.Context(), r.PathValue("token")
	public := token != ""
	owner := ""
	if !public {
		owner = clinicID(r)
	}
	var in bookingRequest
	if !readJSONLimit(w, r, &in, 8192) {
		return
	}
	if err := in.validate(public); err != nil {
		sendBooking(w, nil, err)
		return
	}
	var out appointment
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		s, err := readBookingSettings(ctx, tx, owner, token, true)
		if err != nil {
			return err
		}
		source, status := "clinic", "scheduled"
		if public {
			source = "online"
			// Never merge a reservation into an existing patient's record by phone.
			// Bound repeated reservations even when a caller changes network address.
			var count int
			err = tx.QueryRow(ctx, `SELECT count(*) FROM niva.appointments
     WHERE owner_id=$1 AND guest_phone=$2 AND source='online'
     AND created_at>now()-interval '24 hours' AND status<>'cancelled'`, s.owner, in.Phone).Scan(&count)
			if err != nil {
				return err
			}
			if count >= 3 {
				return bookingConflict("Unable to complete this booking. Please contact the clinic.")
			}
		} else if err = requireActivePatient(ctx, tx, s.owner, in.PatientID); err != nil {
			return err
		}
		if in.WalkIn {
			now := time.Now().In(ist)
			source, status = "walk_in", "waiting"
			in.Date, in.Time = now.Format(time.DateOnly), now.Format("15:04")
		} else if err = s.reserve(ctx, tx, in.Date, in.Time, "", public); err != nil {
			return err
		}
		var id string
		err = tx.QueryRow(ctx, `INSERT INTO niva.appointments(owner_id,patient_id,guest_name,guest_phone,appointment_day,start_minute,duration,reason,status,source)
  VALUES($1,NULLIF($2,'')::uuid,$3,$4,$5::text::date,$6,$7,$8,$9,$10) RETURNING id::text`,
			s.owner, in.PatientID, in.Name, in.Phone, in.Date, minuteOfDay(in.Time), s.Duration, in.Reason, status, source).Scan(&id)
		if err != nil {
			return err
		}
		if err = audit(ctx, tx, s.owner, "appointment."+source, id); err != nil {
			return err
		}
		if public {
			out = appointment{Date: in.Date, Time: in.Time, Duration: s.Duration}
			return nil
		}
		out, err = readAppointment(tx.QueryRow(ctx, selectAppointment+"AND a.id=$2", s.owner, id))
		return err
	})
	if public {
		sendBooking(w, map[string]any{"confirmed": true, "date": out.Date, "time": out.Time, "duration": out.Duration}, err)
		return
	}
	if err == nil && !in.WalkIn {
		out.Confirmation = a.confirmAppointment(ctx, owner, out, newAppointmentClient())
	}
	sendBooking(w, out, err)
}

type changeBooking struct {
	Version   int64  `json:"version"`
	PatientID string `json:"patientId"`
	Status    string `json:"status"`
	Date      string `json:"date"`
	Time      string `json:"time"`
}

func (in changeBooking) operation(current appointment, now time.Time) (string, error) {
	if current.Version != in.Version {
		return "", bookingConflict("This appointment changed. Refresh and try again.")
	}
	switch current.Status {
	case "completed", "cancelled", "no_show":
		return "", bookingConflict("This appointment has ended. Book a new appointment.")
	}
	if in.PatientID != "" && in.Status == "" && in.Date == "" && in.Time == "" {
		if current.PatientID != "" || current.Source != "online" {
			return "", invalidBooking("Only an unlinked online reservation can be linked.")
		}
		return "link", nil
	}
	if in.Date != "" && in.Time != "" && in.Status == "" && in.PatientID == "" {
		if in.Date == current.Date && in.Time == current.Time {
			return "", invalidBooking("Choose a different date or time to reschedule.")
		}
		if current.Status == "in_consultation" {
			return "", bookingConflict("An ongoing consultation cannot be rescheduled.")
		}
		return "reschedule", nil
	}
	if in.Date != "" || in.Time != "" || in.PatientID != "" {
		return "", invalidBooking("Change one appointment detail at a time.")
	}
	switch in.Status {
	case "scheduled", "checked_in", "waiting", "in_consultation", "completed", "cancelled", "no_show":
	default:
		return "", invalidBooking("Choose an appointment status.")
	}
	if current.Date > now.In(ist).Format(time.DateOnly) && in.Status != "cancelled" {
		return "", invalidBooking("Wait until the appointment date to change its status, or reschedule.")
	}
	return in.Status, nil
}

func (a *app) changeAppointment(w http.ResponseWriter, r *http.Request) {
	ctx, owner, id := r.Context(), clinicID(r), r.PathValue("id")
	if !recordUUID.MatchString(id) {
		problem(w, 404, "Appointment not found.")
		return
	}
	var in changeBooking
	if !readJSON(w, r, &in) {
		return
	}
	var out appointment
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		s, err := readBookingSettings(ctx, tx, owner, "", true)
		if err != nil {
			return err
		}
		current, err := readAppointment(tx.QueryRow(ctx, selectAppointment+"AND a.id=$2 FOR UPDATE OF a", owner, id))
		if err != nil {
			return err
		}
		action, err := in.operation(current, time.Now())
		if err != nil {
			return err
		}
		switch action {
		case "link":
			if err = requireActivePatient(ctx, tx, owner, in.PatientID); err != nil {
				return err
			}
			current.PatientID = in.PatientID
		case "reschedule":
			if err = s.reserve(ctx, tx, in.Date, in.Time, id, false); err != nil {
				return err
			}
			current.Date, current.Time, current.Duration, current.Status = in.Date, in.Time, s.Duration, "scheduled"
			if current.Source == "walk_in" {
				current.Source = "clinic"
			}
		default:
			current.Status = in.Status
		}
		_, err = tx.Exec(ctx, `UPDATE niva.appointments SET patient_id=NULLIF($3,'')::uuid,appointment_day=$4::text::date,
   start_minute=$5,duration=$6,source=$7,status=$8,updated_at=clock_timestamp(),version=version+1 WHERE owner_id=$1 AND id=$2`,
			owner, id, current.PatientID, current.Date, minuteOfDay(current.Time), current.Duration, current.Source, current.Status)
		if err != nil {
			return err
		}
		if err = audit(ctx, tx, owner, "appointment."+action, id); err != nil {
			return err
		}
		out, err = readAppointment(tx.QueryRow(ctx, selectAppointment+"AND a.id=$2", owner, id))
		return err
	})
	if err == nil && in.Date != "" {
		out.Confirmation = a.confirmAppointment(ctx, owner, out, newAppointmentClient())
	}
	sendBooking(w, out, err)
}

func cancelPatientAppointments(ctx context.Context, tx pgx.Tx, owner, id string) error {
	_, err := tx.Exec(ctx, `UPDATE niva.appointments SET status='cancelled',version=version+1,updated_at=clock_timestamp()
  WHERE owner_id=$1 AND patient_id=$2 AND status IN ('scheduled','checked_in','waiting','in_consultation')`, owner, id)
	return err
}
