package main

import (
	"errors"
	"net/http"
	"strings"

	"github.com/jackc/pgx/v5"
)

type consultationTemplate struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Complaint string `json:"complaint"`
	Treatment string `json:"treatment"`
	Advice    string `json:"advice"`
	Notes     string `json:"notes"`
}

func (t *consultationTemplate) valid() bool {
	return t.ID == "" && cleanRecordText(80, &t.Name) && t.Name != "" && !strings.ContainsAny(t.Name, "\r\n") &&
		cleanRecordText(4000, &t.Complaint, &t.Treatment, &t.Advice, &t.Notes) &&
		(t.Complaint != "" || t.Treatment != "" || t.Advice != "" || t.Notes != "")
}

func (a *app) consultationTools(w http.ResponseWriter, r *http.Request) {
	ctx, owner := r.Context(), clinicID(r)
	if r.Method == http.MethodGet {
		rows, err := a.db.Query(ctx, `SELECT id::text,name,complaint,treatment,advice,notes FROM niva.consultation_templates WHERE owner_id=$1 ORDER BY lower(name)`, owner)
		if err != nil {
			dbError(w, err)
			return
		}
		templates, err := pgx.CollectRows(rows, pgx.RowToStructByPos[consultationTemplate])
		if err != nil {
			dbError(w, err)
			return
		}
		// Count repeated, short treatment entries once per visit. Do not include
		// associated names, visit notes, links or patient identifiers.
		var suggestions []string
		err = a.db.QueryRow(ctx, `WITH common AS (
 SELECT min(btrim(entry)) AS suggestion, count(DISTINCT id) AS uses
 FROM niva.visits CROSS JOIN LATERAL regexp_split_to_table(treatment,'[;,\n\r]+') AS entry
 WHERE owner_id=$1 AND deleted_at IS NULL AND length(btrim(entry)) BETWEEN 2 AND 100
 AND entry !~* '(@|://|[0-9]{6}|nv-?[0-9]|[<>])'
 GROUP BY lower(btrim(entry)) HAVING count(DISTINCT id)>=2
 ORDER BY uses DESC,suggestion LIMIT 12
) SELECT coalesce(array_agg(suggestion ORDER BY uses DESC,suggestion),'{}'::text[]) FROM common`, owner).Scan(&suggestions)
		if err != nil {
			dbError(w, err)
			return
		}
		reply(w, 200, map[string]any{"templates": templates, "suggestions": suggestions})
		return
	}
	var t consultationTemplate
	status, action := 201, "template.create"
	if r.Method == http.MethodDelete {
		status, action = 200, "template.delete"
		t.ID = r.PathValue("id")
		if !recordUUID.MatchString(t.ID) {
			problem(w, 404, "Template not found.")
			return
		}
	} else {
		if !readJSONLimit(w, r, &t, 128<<10) {
			return
		}
		if !t.valid() {
			problem(w, 400, "Name your template and include at least one consultation field.")
			return
		}
	}
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		if r.Method == http.MethodDelete {
			tag, err := tx.Exec(ctx, `DELETE FROM niva.consultation_templates WHERE owner_id=$1 AND id=$2`, owner, t.ID)
			if err != nil {
				return err
			}
			if tag.RowsAffected() != 1 {
				return pgx.ErrNoRows
			}
		} else {
			err := tx.QueryRow(ctx, `INSERT INTO niva.consultation_templates(owner_id,name,complaint,treatment,advice,notes)
VALUES ($1,$2,$3,$4,$5,$6) ON CONFLICT DO NOTHING RETURNING id::text`, owner, t.Name, t.Complaint, t.Treatment, t.Advice, t.Notes).Scan(&t.ID)
			if err != nil {
				return err
			}
		}
		return audit(ctx, tx, owner, action, t.ID)
	})
	if errors.Is(err, pgx.ErrNoRows) && r.Method == http.MethodPost {
		problem(w, 409, "Choose a different template name.")
		return
	}
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, status, t)
}
