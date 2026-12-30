package main

import (
	"github.com/jackc/pgx/v5"
	"net/http"
)

type followUpEntry struct {
	ID       string `json:"id"`
	Number   int64  `json:"number"`
	Name     string `json:"name"`
	Phone    string `json:"phone"`
	FollowUp string `json:"followUp"`
	Consent  bool   `json:"whatsappConsent"`
}

func (a *app) followUpList(w http.ResponseWriter, r *http.Request) {
	page, ok := recordPagination(r.URL.Query().Get("page"), 1, 1000000)
	if !ok {
		problem(w, 400, "Invalid page.")
		return
	}
	// The latest consultation supersedes older return instructions. Keep scheduled
	// reminders too, with a single contact action per patient and date.
	rows, err := a.db.Query(r.Context(), followUpCTE+` SELECT p.id::text,p.number,p.name,p.phone,to_char(d.follow_up,'YYYY-MM-DD'),p.whatsapp_consent,count(*) OVER()
 FROM due d JOIN niva.patients p ON p.id=d.patient_id AND p.owner_id=$1
 WHERE NOT p.archived ORDER BY d.follow_up,p.number LIMIT 10 OFFSET $2`, clinicID(r), (page-1)*10)
	if err != nil {
		dbError(w, err)
		return
	}
	defer rows.Close()
	total := 0
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (v followUpEntry, err error) {
		err = row.Scan(&v.ID, &v.Number, &v.Name, &v.Phone, &v.FollowUp, &v.Consent, &total)
		return
	})
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, map[string]any{"items": items, "total": total})
}

const followUpCTE = ` WITH latest AS (
 SELECT DISTINCT ON (patient_id) patient_id,follow_up FROM niva.visits
 WHERE owner_id=$1 AND deleted_at IS NULL ORDER BY patient_id,visited_on DESC,created_at DESC,id DESC
 ), due AS (
 SELECT patient_id,follow_up FROM latest WHERE follow_up IS NOT NULL
 UNION SELECT patient_id,follow_up FROM niva.reminders WHERE owner_id=$1 AND status='scheduled'
 )
`
