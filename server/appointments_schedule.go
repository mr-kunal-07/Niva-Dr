package main

import (
	"context"
	"encoding/base64"
	"fmt"
	"net/http"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

type workingDay struct {
	DoctorStart string `json:"doctorStart,omitempty"`
	DoctorEnd   string `json:"doctorEnd,omitempty"`
	Open        bool   `json:"open"`
	Start       string `json:"start"`
	End         string `json:"end"`
}

type bookingHours struct {
	Duration int          `json:"duration"`
	Days     []workingDay `json:"days"`
	Blocked  []string     `json:"blocked"`
}

type bookingSettings struct {
	bookingHours
	Version int64  `json:"version"`
	Enabled bool   `json:"enabled"`
	Token   string `json:"token"`
	owner   string
	clinic  string
}

func defaultBookingHours() bookingHours {
	h := bookingHours{Duration: 15, Days: make([]workingDay, 7), Blocked: []string{}}
	for i := range h.Days {
		h.Days[i] = workingDay{Open: i != 0, Start: "09:00", End: "17:00"}
	}
	return h
}

func minuteOfDay(clock string) int {
	t, err := time.Parse("15:04", clock)
	if err != nil || len(clock) != 5 {
		return -1
	}
	return t.Hour()*60 + t.Minute()
}

func appointmentTime(minute int) string { return fmt.Sprintf("%02d:%02d", minute/60, minute%60) }

func calendarDay(day string) (time.Time, error) {
	d, err := time.ParseInLocation(time.DateOnly, day, ist)
	if err != nil || d.Year() < 1900 {
		return d, invalidBooking("Choose a valid date.")
	}
	return d, nil
}

func (h bookingHours) validate() error {
	if h.Duration < 5 || h.Duration > 180 {
		return invalidBooking("Consultations must last 5–180 minutes.")
	}
	if len(h.Days) != 7 || h.Blocked == nil || len(h.Blocked) > 365 {
		return invalidBooking("Set hours for seven days and block up to 365 dates.")
	}
	for _, d := range h.Days {
		if !d.Open && d.Start == "" && d.End == "" && d.DoctorStart == "" && d.DoctorEnd == "" {
			continue
		}
		start, end := minuteOfDay(d.Start), minuteOfDay(d.End)
		if d.DoctorStart != "" || d.DoctorEnd != "" {
			a, b := minuteOfDay(d.DoctorStart), minuteOfDay(d.DoctorEnd)
			if !d.Open || a < start || b > end || a < 0 || a+h.Duration > b {
				return invalidBooking("Doctor availability must fit inside clinic hours and allow a full consultation.")
			}
		}
		if start < 0 || end <= start || (d.Open && start+h.Duration > end) {
			return invalidBooking("Check opening and closing times. Each working day must fit a full consultation.")
		}
	}
	blocked := map[string]bool{}
	for _, day := range h.Blocked {
		if _, err := calendarDay(day); err != nil {
			return err
		}
		if blocked[day] {
			return invalidBooking("Block a date only once.")
		}
		blocked[day] = true
	}
	return nil
}

func (h bookingHours) window(day time.Time) (int, int) {
	d := h.Days[day.Weekday()]
	if !d.Open || slices.Contains(h.Blocked, day.Format(time.DateOnly)) {
		return 0, 0
	}
	if d.DoctorStart != "" {
		return minuteOfDay(d.DoctorStart), minuteOfDay(d.DoctorEnd)
	}
	return minuteOfDay(d.Start), minuteOfDay(d.End)
}

type slotReader interface {
	QueryRow(context.Context, string, ...any) pgx.Row
	Query(context.Context, string, ...any) (pgx.Rows, error)
}

// Mutations take the same owner-row lock before checking availability. The next
// statement sees committed slots, including if the prior duration was different.
func readBookingSettings(ctx context.Context, db slotReader, owner, token string, lock bool) (s bookingSettings, err error) {
	query := `SELECT id::text,clinic_name,booking_hours,booking_version,coalesce(booking_token,'') FROM niva.owners WHERE `
	var arg string
	if owner != "" {
		query += "id=$1"
		arg = owner
	} else {
		if len(token) != 43 {
			return s, pgx.ErrNoRows
		}
		query += "booking_token=$1"
		arg = token
	}
	if lock {
		query += " FOR NO KEY UPDATE"
	}
	var hours *bookingHours
	err = db.QueryRow(ctx, query, arg).Scan(&s.owner, &s.clinic, &hours, &s.Version, &s.Token)
	if err != nil {
		return
	}
	s.Enabled = s.Token != ""
	if hours == nil {
		s.bookingHours = defaultBookingHours()
	} else {
		s.bookingHours = *hours
	}
	return
}

// Do not silently invalidate existing appointments when a holiday or hours change.
func (s bookingSettings) checkUpcoming(ctx context.Context, tx pgx.Tx, now time.Time) error {
	now = now.In(ist)
	rows, err := tx.Query(ctx, `SELECT to_char(appointment_day,'YYYY-MM-DD'),start_minute,duration
  FROM niva.appointments WHERE owner_id=$1 AND source<>'walk_in'
  AND (appointment_day>$2::text::date OR (appointment_day=$2::text::date AND start_minute>=$3))
  AND status IN ('scheduled','checked_in','waiting','in_consultation') ORDER BY appointment_day,start_minute`, s.owner, now.Format(time.DateOnly), now.Hour()*60+now.Minute())
	if err != nil {
		return err
	}
	var day string
	var minute, duration int
	_, err = pgx.ForEachRow(rows, []any{&day, &minute, &duration}, func() error {
		date, err := calendarDay(day)
		if err != nil {
			return err
		}
		open, close := s.window(date)
		if minute < open || minute+duration > close {
			return bookingConflict("Move or cancel the appointment on " + date.Format(displayDateLayout) + " at " + appointmentTime(minute) + " before closing those hours.")
		}
		return nil
	})
	return err
}

func (a *app) appointmentSettings(w http.ResponseWriter, r *http.Request) {
	ctx, owner := r.Context(), clinicID(r)
	if r.Method == http.MethodGet {
		s, err := readBookingSettings(ctx, a.db, owner, "", false)
		sendBooking(w, s, err)
		return
	}
	var in struct {
		bookingSettings
		Rotate bool `json:"rotate"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	if err := in.validate(); err != nil {
		sendBooking(w, nil, err)
		return
	}
	var saved bookingSettings
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		s, err := readBookingSettings(ctx, tx, owner, "", true)
		if err != nil {
			return err
		}
		if s.Version != in.Version {
			return bookingConflict("Availability changed on another device. Refresh before saving.")
		}
		s.bookingHours = in.bookingHours
		if err = s.checkUpcoming(ctx, tx, time.Now()); err != nil {
			return err
		}
		if !in.Enabled {
			s.Token = ""
		} else if in.Rotate || s.Token == "" {
			s.Token = base64.RawURLEncoding.EncodeToString(randomBytes())
		}
		s.Enabled = in.Enabled
		s.Version++
		_, err = tx.Exec(ctx, `UPDATE niva.owners SET booking_token=NULLIF($2,''),booking_hours=$3,booking_version=$4 WHERE id=$1`, owner, s.Token, s.bookingHours, s.Version)
		if err != nil {
			return err
		}
		saved = s
		return audit(ctx, tx, owner, "appointments.settings", owner)
	})
	sendBooking(w, saved, err)
}

type occupiedSlot struct{ Start, Duration int }

func (h bookingHours) available(day, now time.Time, busy []occupiedSlot) []string {
	slots := []string{}
	start, end := h.window(day)
	for m := start; m+h.Duration <= end; m += h.Duration {
		if !day.Add(time.Duration(m) * time.Minute).After(now) {
			continue
		}
		overlap := false
		for _, b := range busy {
			if b.Start < m+h.Duration && m < b.Start+b.Duration {
				overlap = true
				break
			}
		}
		if !overlap {
			slots = append(slots, appointmentTime(m))
		}
	}
	return slots
}

func (s bookingSettings) slots(ctx context.Context, db slotReader, day, exclude string, public bool, now time.Time) ([]string, error) {
	date, err := calendarDay(day)
	if err != nil {
		return nil, err
	}
	limit := 365
	if public {
		limit = 90
	}
	now = now.In(ist)
	if day < now.Format(time.DateOnly) || day > now.AddDate(0, 0, limit).Format(time.DateOnly) {
		return nil, invalidBooking(fmt.Sprintf("Choose today or a date within the next %d days.", limit))
	}
	if exclude != "" && (public || !recordUUID.MatchString(exclude)) {
		return nil, invalidBooking("Invalid appointment.")
	}
	rows, err := db.Query(ctx, `SELECT start_minute,duration FROM niva.appointments
 WHERE owner_id=$1 AND appointment_day=$2::text::date AND source<>'walk_in'
 AND status NOT IN ('cancelled','no_show') AND id::text<>$3`, s.owner, day, exclude)
	if err != nil {
		return nil, err
	}
	busy, err := pgx.CollectRows(rows, pgx.RowToStructByPos[occupiedSlot])
	if err != nil {
		return nil, err
	}
	return s.available(date, now, busy), nil
}

func (s bookingSettings) reserve(ctx context.Context, tx pgx.Tx, day, clock, exclude string, public bool) error {
	slots, err := s.slots(ctx, tx, day, exclude, public, time.Now())
	if err != nil {
		return err
	}
	if !slices.Contains(slots, clock) {
		return bookingConflict("That time is no longer available. Choose another slot.")
	}
	return nil
}

func (a *app) appointmentSlots(w http.ResponseWriter, r *http.Request) {
	ctx, token := r.Context(), r.PathValue("token")
	owner := ""
	if token == "" {
		owner = clinicID(r)
	}
	s, err := readBookingSettings(ctx, a.db, owner, token, false)
	if err != nil {
		sendBooking(w, nil, err)
		return
	}
	q := r.URL.Query()
	slots, err := s.slots(ctx, a.db, q.Get("date"), q.Get("exclude"), token != "", time.Now())
	sendBooking(w, map[string]any{"slots": slots, "duration": s.Duration, "clinicName": s.clinic}, err)
}
