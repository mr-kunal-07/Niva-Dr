package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

type reminder struct {
	ID          string    `json:"id"`
	PatientID   string    `json:"patientId"`
	PatientName string    `json:"patientName"`
	Number      int64     `json:"number"`
	Channel     string    `json:"channel"`
	FollowUp    string    `json:"followUp"`
	DueAt       time.Time `json:"dueAt"`
	Status      string    `json:"status"`
	LastError   string    `json:"lastError"`
	CreatedAt   time.Time `json:"createdAt"`
}

type reminderTimes struct {
	FollowUp string    `json:"followUp"`
	DueAt    time.Time `json:"dueAt"`
}

func (s reminderTimes) validate(now time.Time) string {
	date, err := time.ParseInLocation(time.DateOnly, s.FollowUp, ist)
	switch {
	case err != nil:
		return "Select a valid follow-up date."
	case !s.DueAt.After(now):
		return "Choose a reminder time in the future."
	case !s.DueAt.Before(date.AddDate(0, 0, 1)):
		return "Schedule the reminder on or before the follow-up date (IST)."
	}
	return ""
}

func (a *app) reminders(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodPost {
		a.createReminder(w, r)
		return
	}
	q := r.URL.Query()
	pid, status := q.Get("patientId"), q.Get("status")
	if pid != "" && !recordUUID.MatchString(pid) {
		problem(w, 400, "Invalid patient ID.")
		return
	}
	switch status {
	case "", "scheduled", "sending", "accepted", "delivered", "failed", "cancelled", "unknown":
	default:
		problem(w, 400, "Invalid reminder status.")
		return
	}
	page, _ := strconv.Atoi(q.Get("page"))
	limit, _ := strconv.Atoi(q.Get("limit"))
	if page < 1 || page > 1000000 {
		page = 1
	}
	if limit < 1 {
		limit = 20
	}
	if limit > 100 {
		limit = 100
	}

	const filter = ` FROM niva.reminders r JOIN niva.patients p ON p.id=r.patient_id AND p.owner_id=r.owner_id
        WHERE r.owner_id=$1 AND ($2::text='' OR r.patient_id=nullif($2,'')::uuid) AND ($3::text='' OR r.status=$3)`
	ctx, owner := r.Context(), clinicID(r)
	var total int
	if err := a.db.QueryRow(ctx, "SELECT count(*)"+filter, owner, pid, status).Scan(&total); err != nil {
		dbError(w, err)
		return
	}
	rows, err := a.db.Query(ctx, `SELECT r.id::text,r.patient_id::text,p.name,p.number,r.channel,
        to_char(r.follow_up,'YYYY-MM-DD'),r.due_at,r.status,r.last_error,r.created_at`+filter+`
        ORDER BY CASE WHEN r.status='scheduled' THEN r.due_at END NULLS LAST, r.updated_at DESC, r.id LIMIT $4 OFFSET $5`,
		owner, pid, status, limit, (page-1)*limit)
	if err != nil {
		dbError(w, err)
		return
	}
	defer rows.Close()
	records := []reminder{}
	for rows.Next() {
		var m reminder
		if err := rows.Scan(&m.ID, &m.PatientID, &m.PatientName, &m.Number, &m.Channel, &m.FollowUp, &m.DueAt, &m.Status, &m.LastError, &m.CreatedAt); err != nil {
			dbError(w, err)
			return
		}
		records = append(records, m)
	}
	if err := rows.Err(); err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, map[string]any{"reminders": records, "total": total, "channels": newReminderClient().channels()})
}

type reminderContact struct {
	phone                   string
	sms, whatsapp, archived bool
}

func (p reminderContact) validate(channel, original string) string {
	switch {
	case p.archived:
		return "Restore the patient before scheduling reminders."
	case p.phone != original:
		return "The phone number changed. Cancel this reminder and create a new one."
	case !recordPhone.MatchString(p.phone):
		return "Add a phone number with a country code first."
	case channel == "sms" && !p.sms:
		return "Record the patient’s SMS consent first."
	case channel == "whatsapp" && !p.whatsapp:
		return "Record the patient’s WhatsApp consent first."
	case channel != "sms" && channel != "whatsapp":
		return "Choose SMS or WhatsApp."
	}
	return ""
}

func (a *app) createReminder(w http.ResponseWriter, r *http.Request) {
	var in struct {
		reminderTimes
		PatientID string `json:"patientId"`
		Channel   string `json:"channel"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	if !recordUUID.MatchString(in.PatientID) {
		problem(w, 400, "Choose a patient.")
		return
	}
	if msg := in.validate(time.Now()); msg != "" {
		problem(w, 400, msg)
		return
	}

	ctx, owner := r.Context(), clinicID(r)
	tx, err := a.db.Begin(ctx)
	if err != nil {
		dbError(w, err)
		return
	}
	defer tx.Rollback(ctx)
	var p reminderContact
	err = tx.QueryRow(ctx, `SELECT phone,sms_consent,whatsapp_consent,archived FROM niva.patients
        WHERE owner_id=$1 AND id=$2 FOR SHARE`, owner, in.PatientID).Scan(&p.phone, &p.sms, &p.whatsapp, &p.archived)
	if errors.Is(err, pgx.ErrNoRows) {
		problem(w, 404, "Patient not found.")
		return
	}
	if err != nil {
		dbError(w, err)
		return
	}
	if msg := p.validate(in.Channel, p.phone); msg != "" {
		problem(w, 409, msg)
		return
	}
	var id string
	err = tx.QueryRow(ctx, `INSERT INTO niva.reminders (owner_id,patient_id,channel,follow_up,due_at,recipient)
        VALUES ($1,$2,$3,$4::text::date,$5,$6) RETURNING id::text`,
		owner, in.PatientID, in.Channel, in.FollowUp, in.DueAt, p.phone).Scan(&id)
	finishReminder(w, r, tx, err, "schedule", id)
}

func (a *app) updateReminder(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var in struct {
		reminderTimes
		Action string `json:"action"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	if !recordUUID.MatchString(id) {
		problem(w, 400, "Invalid reminder ID.")
		return
	}
	if in.Action != "cancel" && in.Action != "retry" && in.Action != "reschedule" {
		problem(w, 400, "Unknown reminder action.")
		return
	}

	ctx, owner := r.Context(), clinicID(r)
	tx, err := a.db.Begin(ctx)
	if err != nil {
		dbError(w, err)
		return
	}
	defer tx.Rollback(ctx)
	var status, channel, recipient, followUp string
	var p reminderContact
	err = tx.QueryRow(ctx, `SELECT r.status,r.channel,r.recipient,to_char(r.follow_up,'YYYY-MM-DD'),p.phone,
        p.sms_consent,p.whatsapp_consent,p.archived FROM niva.patients p JOIN niva.reminders r
        ON p.owner_id=r.owner_id AND p.id=r.patient_id
        WHERE r.owner_id=$1 AND r.id=$2 FOR SHARE OF p FOR UPDATE OF r`, owner, id).
		Scan(&status, &channel, &recipient, &followUp, &p.phone, &p.sms, &p.whatsapp, &p.archived)
	if errors.Is(err, pgx.ErrNoRows) {
		problem(w, 404, "Reminder not found.")
		return
	}
	if err != nil {
		dbError(w, err)
		return
	}
	if !(status == "scheduled" && (in.Action == "reschedule" || in.Action == "cancel") ||
		status == "failed" && (in.Action == "retry" || in.Action == "cancel")) {
		problem(w, 409, "This action is unavailable for the current reminder status.")
		return
	}
	if in.Action == "cancel" {
		_, err = tx.Exec(ctx, `UPDATE niva.reminders SET status='cancelled',updated_at=now()
            WHERE owner_id=$1 AND id=$2`, owner, id)
	} else {
		if in.FollowUp == "" {
			in.FollowUp = followUp
		}
		if msg := in.validate(time.Now()); msg != "" {
			problem(w, 400, msg)
			return
		}
		if msg := p.validate(channel, recipient); msg != "" {
			problem(w, 409, msg)
			return
		}
		_, err = tx.Exec(ctx, `UPDATE niva.reminders SET status='scheduled',due_at=$3,follow_up=$4::text::date,
            last_error='',provider_sid='',updated_at=now() WHERE owner_id=$1 AND id=$2`, owner, id, in.DueAt, in.FollowUp)
	}
	finishReminder(w, r, tx, err, in.Action, id)
}

func finishReminder(w http.ResponseWriter, r *http.Request, tx pgx.Tx, err error, action, id string) {
	var conflict *pgconn.PgError
	if errors.As(err, &conflict) && conflict.Code == "23505" {
		problem(w, 409, "A reminder already exists for this patient, channel and follow-up date.")
		return
	}
	if err == nil {
		err = audit(r.Context(), tx, clinicID(r), "reminder."+action, id)
	}
	if err == nil {
		err = tx.Commit(r.Context())
	}
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, map[string]bool{"ok": true})
}

type reminderClient struct {
	enabled                                   bool
	account, token, smsFrom, waFrom, template string
	client                                    *http.Client
}

func newReminderClient() reminderClient {
	return reminderClient{
		enabled: os.Getenv("REMINDERS_ENABLED") == "true",
		account: os.Getenv("TWILIO_ACCOUNT_SID"), token: os.Getenv("TWILIO_AUTH_TOKEN"),
		smsFrom:  os.Getenv("TWILIO_SMS_FROM"),
		waFrom:   strings.TrimPrefix(os.Getenv("TWILIO_WHATSAPP_FROM"), "whatsapp:"),
		template: os.Getenv("TWILIO_WHATSAPP_CONTENT_SID"),
		client:   &http.Client{Timeout: 12 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }},
	}
}

var twilioAccount = regexp.MustCompile(`^AC[0-9a-fA-F]{32}$`)
var twilioContent = regexp.MustCompile(`^HX[0-9a-fA-F]{32}$`)
var twilioMessage = regexp.MustCompile(`^(SM|MM)[0-9a-fA-F]{32}$`)
var smsSenderID = regexp.MustCompile(`^[a-zA-Z][a-zA-Z0-9]{0,10}$`)

func (c reminderClient) channels() map[string]bool {
	enabled := c.enabled && twilioAccount.MatchString(c.account) && strings.TrimSpace(c.token) != ""
	return map[string]bool{
		"sms":      enabled && (recordPhone.MatchString(c.smsFrom) || smsSenderID.MatchString(c.smsFrom)),
		"whatsapp": enabled && recordPhone.MatchString(c.waFrom) && twilioContent.MatchString(c.template),
	}
}

type reminderResult struct{ status, sid, reason string }

func (c reminderClient) send(ctx context.Context, channel, phone string, followUp time.Time) reminderResult {
	if !c.channels()[channel] || !recordPhone.MatchString(phone) {
		return reminderResult{status: "failed", reason: "Verify the sender configuration and phone number."}
	}
	date := followUp.Format(displayDateLayout)
	values := url.Values{"ValidityPeriod": {"900"}}
	if channel == "whatsapp" {
		vars, _ := json.Marshal(map[string]string{"1": date})
		values.Set("From", "whatsapp:"+c.waFrom)
		values.Set("To", "whatsapp:"+phone)
		values.Set("ContentSid", c.template)
		values.Set("ContentVariables", string(vars))
	} else {
		values.Set("From", c.smsFrom)
		values.Set("To", phone)
		values.Set("Body", "Your follow-up is on "+date+". Reply STOP to unsubscribe.")
	}
	return c.request(ctx, "", values)
}

// An ambiguous POST must never be replayed automatically. The provider may have
// accepted the message even when the connection was lost before its response.
func (c reminderClient) request(ctx context.Context, sid string, values url.Values) reminderResult {
	unknown := reminderResult{status: "unknown", reason: "Check the Twilio message log before taking further action."}
	method, endpoint := http.MethodPost, "https://api.twilio.com/2010-04-01/Accounts/"+c.account+"/Messages"
	if sid != "" {
		if !twilioMessage.MatchString(sid) {
			return unknown
		}
		method = http.MethodGet
		endpoint += "/" + sid
	}
	req, err := http.NewRequestWithContext(ctx, method, endpoint+".json", strings.NewReader(values.Encode()))
	if err != nil {
		return unknown
	}
	req.SetBasicAuth(c.account, c.token)
	if method == http.MethodPost {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	resp, err := c.client.Do(req)
	if err != nil {
		return unknown
	}
	defer resp.Body.Close()

	if resp.StatusCode/100 != 2 {
		if method == http.MethodPost && resp.StatusCode/100 == 4 && resp.StatusCode != http.StatusRequestTimeout {
			return reminderResult{status: "failed", reason: "Twilio rejected the message (HTTP " + strconv.Itoa(resp.StatusCode) + "). Check sender settings and consent."}
		}
		return unknown
	}
	var msg struct{ SID, Status string }
	if json.NewDecoder(io.LimitReader(resp.Body, 65536)).Decode(&msg) != nil || !twilioMessage.MatchString(msg.SID) || (sid != "" && sid != msg.SID) {
		return unknown
	}
	switch msg.Status {
	case "read", "delivered":
		return reminderResult{status: "delivered", sid: msg.SID}
	case "failed", "undelivered", "canceled":
		return reminderResult{status: "failed", sid: msg.SID, reason: "Twilio reported non-delivery. Check the message log before retrying."}
	case "accepted", "scheduled", "queued", "sending", "sent":
		return reminderResult{status: "accepted", sid: msg.SID}
	}
	return unknown
}

// A committed claim is durable across process restarts. Every worker claims
// one row at a time to keep the consent check close to the provider request.
func (a *app) runReminders(ctx context.Context) {
	c := newReminderClient()
	channels := c.channels()
	if !channels["sms"] && !channels["whatsapp"] {
		return
	}
	ticker := time.NewTicker(30 * time.Second)
	defer ticker.Stop()
	for {
		if err := a.reminderBatch(ctx, c); err != nil && ctx.Err() == nil {
			// The database or provider may include patient data in an error.
			log.Print("Reminder processing interrupted. The scheduler will recheck the queue.")
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

func (a *app) reminderBatch(ctx context.Context, c reminderClient) error {
	enabled := c.channels()
	if _, err := a.db.Exec(ctx, `UPDATE niva.reminders SET status='unknown',updated_at=now(),
        last_error='Sending was interrupted. Check the Twilio message log before taking further action.'
        WHERE status='sending' AND updated_at<now()-interval '5 minutes'`); err != nil {
		return err
	}
	// Do not send old reminders after a restart or a period with messaging disabled.
	if _, err := a.db.Exec(ctx, `UPDATE niva.reminders SET status='failed',updated_at=now(),last_error='The follow-up date has passed.'
        WHERE status='scheduled' AND follow_up<(now() AT TIME ZONE 'Asia/Kolkata')::date`); err != nil {
		return err
	}

	for i := 0; i < 30; i++ {
		var id, channel, recipient string
		var p reminderContact
		var date time.Time
		err := a.db.QueryRow(ctx, `WITH next AS (
             SELECT r.id,p.phone,p.archived,p.sms_consent,p.whatsapp_consent
             FROM niva.reminders r JOIN niva.patients p ON p.id=r.patient_id AND p.owner_id=r.owner_id

             WHERE r.status='scheduled' AND r.due_at<=now()
             AND r.follow_up>=(now() AT TIME ZONE 'Asia/Kolkata')::date
             AND (($1 AND r.channel='sms') OR ($2 AND r.channel='whatsapp'))
             ORDER BY r.due_at,r.id LIMIT 1 FOR UPDATE OF p,r SKIP LOCKED
        )
        UPDATE niva.reminders r SET status='sending',updated_at=now() FROM next WHERE r.id=next.id
        RETURNING r.id::text,r.channel,r.recipient,r.follow_up,next.phone,next.archived,next.sms_consent,next.whatsapp_consent`,
			enabled["sms"], enabled["whatsapp"]).Scan(&id, &channel, &recipient, &date, &p.phone, &p.archived, &p.sms, &p.whatsapp)
		if errors.Is(err, pgx.ErrNoRows) {
			break
		}
		if err != nil {
			return err
		}
		var result reminderResult
		if msg := p.validate(channel, recipient); msg != "" {
			result = reminderResult{status: "cancelled", reason: msg}
		} else {
			result = c.send(ctx, channel, recipient, date)
		}
		if _, err := a.db.Exec(ctx, `UPDATE niva.reminders SET status=$2,provider_sid=$3,last_error=$4,updated_at=now()
            WHERE id=$1 AND status='sending'`, id, result.status, result.sid, result.reason); err != nil {
			return err
		}
	}

	// Poll receipts without an internet-facing webhook. An unsuccessful GET is
	// safe to repeat later and must never result in a second POST.
	for i := 0; i < 30; i++ {
		var id, sid string
		err := a.db.QueryRow(ctx, `WITH next AS (
            SELECT id FROM niva.reminders WHERE status='accepted' AND provider_sid<>''
              AND due_at>now()-interval '2 days'
              AND updated_at<now()-CASE WHEN due_at>now()-interval '10 minutes' THEN interval '1 minute' ELSE interval '30 minutes' END
            ORDER BY updated_at,id LIMIT 1 FOR UPDATE SKIP LOCKED
        )
        UPDATE niva.reminders r SET updated_at=now() FROM next WHERE next.id=r.id
        RETURNING r.id::text,r.provider_sid`).Scan(&id, &sid)
		if errors.Is(err, pgx.ErrNoRows) {
			break
		}
		if err != nil {
			return err
		}
		result := c.request(ctx, sid, nil)
		if result.status == "delivered" || result.status == "failed" {
			if _, err := a.db.Exec(ctx, `UPDATE niva.reminders SET status=$2,last_error=$3,updated_at=now()
                WHERE id=$1 AND status='accepted' AND provider_sid=$4`, id, result.status, result.reason, sid); err != nil {
				return err
			}
		}
	}
	return nil
}
