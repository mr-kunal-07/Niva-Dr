package main

import (
	"context"
	"encoding/json"
	"log"
	"net/url"
	"os"
	"time"

	"github.com/jackc/pgx/v5"
)

// Appointment notifications and reminder dispatch are separate opt-ins.
// Use a dedicated two-variable template, never the follow-up template.
func newAppointmentClient() reminderClient {
	c := newReminderClient()
	c.enabled = os.Getenv("APPOINTMENT_CONFIRMATIONS_ENABLED") == "true"
	c.template = os.Getenv("TWILIO_APPOINTMENT_CONTENT_SID")
	c.client.Timeout = 3500 * time.Millisecond
	return c
}

func (c reminderClient) sendAppointment(ctx context.Context, phone string, start time.Time) string {
	start = start.In(ist)
	vars, _ := json.Marshal(map[string]string{"1": start.Format(displayDateLayout), "2": start.Format("3:04 PM MST")})
	return c.request(ctx, "", url.Values{
		"From": {"whatsapp:" + c.waFrom}, "To": {"whatsapp:" + phone},
		"ContentSid": {c.template}, "ContentVariables": {string(vars)}, "ValidityPeriod": {"900"},
	}).status
}

// Called exactly once after a successful new reservation or a version-checked
// change of slot. The booking is already committed even if delivery fails.
// Never retry an ambiguous POST. Returning an error here could provoke a
// duplicate reservation or an accidental second manual confirmation.
func (a *app) confirmAppointment(ctx context.Context, owner string, item appointment, c reminderClient) string {
	if !c.channels()["whatsapp"] {
		return "disabled"
	}
	if !item.WhatsAppConsent || !recordPhone.MatchString(item.Phone) || item.Status != "scheduled" || item.Source == "walk_in" || item.PatientID == "" {
		return "skipped"
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	status := "skipped"
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		// Acquire locks in the same order as patient archival. Hold only these
		// two rows during the bounded POST to serialize consent/slot changes.
		var ok bool
		err := tx.QueryRow(ctx, `SELECT true FROM niva.patients WHERE owner_id=$1 AND id=$2
   AND NOT archived AND whatsapp_consent AND phone=$3 FOR SHARE`, owner, item.PatientID, item.Phone).Scan(&ok)
		if err != nil {
			return err
		}
		var start time.Time
		err = tx.QueryRow(ctx, `SELECT (appointment_day + start_minute*interval '1 minute') AT TIME ZONE 'Asia/Kolkata'
    FROM niva.appointments WHERE owner_id=$1 AND id=$2 AND patient_id=$3 AND version=$4
    AND status='scheduled' AND source<>'walk_in' FOR SHARE`, owner, item.ID, item.PatientID, item.Version).Scan(&start)
		if err != nil {
			return err
		}
		if !start.After(time.Now()) || ctx.Err() != nil {
			return nil
		}
		status = c.sendAppointment(ctx, item.Phone, start)
		return audit(ctx, tx, owner, "appointment.whatsapp."+status, item.ID)
	})
	if err != nil && status != "skipped" {
		log.Print("Appointment confirmation audit unavailable. Check provider logs before any manual contact.")
	}
	return status
}
