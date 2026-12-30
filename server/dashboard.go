package main

import (
	"errors"
	"github.com/jackc/pgx/v5"
	"net/http"
	"time"
)

type dailyCount struct {
	Paid     float64 `json:"paid"`
	Label    string  `json:"label"`
	Visits   int64   `json:"visits"`
	Patients int64   `json:"patients"`
}

type clinicDashboard struct {
	Paid             float64         `json:"paid"`
	PreviousPatients int64           `json:"previousPatients"`
	PreviousVisits   int64           `json:"previousVisits"`
	PreviousPaid     float64         `json:"previousPaid"`
	Overdue          int64           `json:"overdue"`
	DueToday         []followUpEntry `json:"dueToday"`

	Patients       int64           `json:"patients"`
	NewPatients    int64           `json:"newPatients"`
	Visits         int64           `json:"visits"`
	UniquePatients int64           `json:"uniquePatients"`
	FollowUps      int64           `json:"followUps"`
	Trend          []dailyCount    `json:"trend"`
	Recent         []patientRecord `json:"recent"`
}

// Use the clinic's calendar throughout. Visits are dates, registrations and reminder due times are instants.
func dashboardWindow(period string, now time.Time) (start, end time.Time, trend []dailyCount) {
	days := map[string]int{"day": 1, "": 7, "week": 7, "month": 30}[period]
	if days == 0 {
		return
	}
	year, month, day := now.In(ist).Date()
	end = time.Date(year, month, day+1, 0, 0, 0, 0, ist)
	start = end.AddDate(0, 0, -days)
	trend = make([]dailyCount, days)
	for i := range trend {
		t := start.AddDate(0, 0, i)
		switch days {
		case 1:
			trend[i].Label = "Today"
		case 7:
			trend[i].Label = t.Format("Mon")
		default:
			trend[i].Label = t.Format(displayDateLayout)
		}
	}
	return
}

func dashboardRange(period, from, to string, now time.Time) (start, end time.Time, trend []dailyCount) {
	if period == "yesterday" {
		start, end, trend = dashboardWindow("day", now.AddDate(0, 0, -1))
		trend[0].Label = "Yesterday"
		return
	}
	if period != "custom" {
		return dashboardWindow(period, now)
	}
	if !validRecordDate(from, now) || !validRecordDate(to, now) || from > to {
		return
	}
	start, _ = time.ParseInLocation(time.DateOnly, from, ist)
	end, _ = time.ParseInLocation(time.DateOnly, to, ist)
	end = end.AddDate(0, 0, 1)
	days := int(end.Sub(start) / (24 * time.Hour))
	if days > 366 {
		return
	}
	trend = make([]dailyCount, days)
	for i := range trend {
		trend[i].Label = start.AddDate(0, 0, i).Format(displayDateLayout)
	}
	return
}
func (a *app) dashboard(w http.ResponseWriter, r *http.Request) {
	now := time.Now().In(ist)
	q := r.URL.Query()
	start, end, trend := dashboardRange(q.Get("period"), q.Get("from"), q.Get("to"), now)
	if trend == nil {
		problem(w, 400, "Choose a valid period of up to 366 days ending today or earlier.")
		return
	}
	owner := clinicID(r)
	out := clinicDashboard{Trend: trend}
	batch := &pgx.Batch{}
	// Archiving removes a patient from the active directory without erasing activity in historical reports.
	batch.Queue(`
 SELECT (SELECT count(*) FROM niva.patients WHERE owner_id=$1 AND NOT archived),
 count(DISTINCT patient_id) FILTER (WHERE visited_on >= $2::text::date),
 coalesce(sum(amount_paid) FILTER (WHERE visited_on >= $2::text::date),0)::float8,
 count(DISTINCT patient_id) FILTER (WHERE visited_on < $2::text::date),
 count(*) FILTER (WHERE visited_on < $2::text::date),
 coalesce(sum(amount_paid) FILTER (WHERE visited_on < $2::text::date),0)::float8
 FROM niva.visits WHERE deleted_at IS NULL AND owner_id=$1
 AND visited_on >= $4::text::date AND visited_on < $3::text::date`,
		owner, start.Format(time.DateOnly), end.Format(time.DateOnly), start.AddDate(0, 0, -len(trend)).Format(time.DateOnly))
	batch.Queue(followUpCTE+`
 SELECT count(*) FILTER(WHERE follow_up >= $2::text::date AND follow_up < $3::text::date),
 count(*) FILTER(WHERE follow_up < $4::text::date)
 FROM due d JOIN niva.patients p ON p.id=d.patient_id AND p.owner_id=$1 WHERE NOT p.archived`, owner, start.Format(time.DateOnly), end.Format(time.DateOnly), now.Format(time.DateOnly))
	batch.Queue(followUpCTE+`
 SELECT p.id::text,p.number,p.name,p.phone,p.whatsapp_consent
 FROM due d JOIN niva.patients p ON p.id=d.patient_id AND p.owner_id=$1
 WHERE NOT p.archived AND d.follow_up=$2::text::date ORDER BY p.number`, owner, now.Format(time.DateOnly))
	batch.Queue(`
		SELECT visited_on - $2::text::date, count(*), 0::bigint,coalesce(sum(amount_paid),0)::float8 FROM niva.visits WHERE deleted_at IS NULL AND owner_id=$1
		  AND visited_on >= $2::text::date AND visited_on < $3::text::date GROUP BY 1
		UNION ALL
		SELECT (created_at AT TIME ZONE 'Asia/Kolkata')::date - $2::text::date, 0::bigint, count(*),0::float8
		  FROM niva.patients WHERE owner_id=$1 AND created_at >= $4 AND created_at < $5 GROUP BY 1`,
		owner, start.Format(time.DateOnly), end.Format(time.DateOnly), start, end)
	batch.Queue(patientSelect+` AND NOT p.archived
		ORDER BY greatest(stats.latest,(p.created_at AT TIME ZONE 'Asia/Kolkata')::date) DESC,
		stats.latest DESC NULLS LAST,p.created_at DESC,p.id LIMIT 5`, owner)
	result := a.db.SendBatch(r.Context(), batch)
	defer result.Close()
	if err := result.QueryRow().Scan(&out.Patients, &out.UniquePatients, &out.Paid, &out.PreviousPatients, &out.PreviousVisits, &out.PreviousPaid); err != nil {
		dbError(w, err)
		return
	}
	if err := result.QueryRow().Scan(&out.FollowUps, &out.Overdue); err != nil {
		dbError(w, err)
		return
	}
	rows, err := result.Query()
	if err != nil {
		dbError(w, err)
		return
	}
	out.DueToday, err = pgx.CollectRows(rows, func(row pgx.CollectableRow) (v followUpEntry, err error) {
		v.FollowUp = now.Format(time.DateOnly)
		err = row.Scan(&v.ID, &v.Number, &v.Name, &v.Phone, &v.Consent)
		return
	})
	if err != nil {
		dbError(w, err)
		return
	}
	rows, err = result.Query()
	if err != nil {
		dbError(w, err)
		return
	}
	var index int
	var visits, patients int64
	var paid float64
	_, err = pgx.ForEachRow(rows, []any{&index, &visits, &patients, &paid}, func() error {
		if index < 0 || index >= len(trend) {
			return errors.New("invalid dashboard day")
		}
		trend[index].Paid += paid
		trend[index].Visits += visits
		trend[index].Patients += patients
		out.Visits += visits
		out.NewPatients += patients
		return nil
	})
	if err != nil {
		dbError(w, err)
		return
	}
	rows, err = result.Query()
	if err != nil {
		dbError(w, err)
		return
	}
	out.Recent, err = collectPatients(rows)
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, out)
}
