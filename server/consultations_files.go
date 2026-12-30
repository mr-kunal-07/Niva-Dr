package main

import (
	"bytes"
	"encoding/base64"
	"errors"
	"image"
	"mime"
	"net/http"
	"path"
	"strings"
	"unicode"

	"github.com/jackc/pgx/v5"
)

type fileInfo struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type visitUpload struct {
	Name  string `json:"name"`
	Data  string `json:"data"`
	bytes []byte
}

func validateUploads(files []visitUpload) error {
	limit := errors.New("Attach up to 3 reports at a time, no more than 5 MB in total.")
	invalid := errors.New("Choose a valid PDF, JPEG or PNG report with a simple filename.")
	if len(files) > 3 {
		return limit
	}
	remaining := 5 << 20
	for i := range files {
		f := &files[i]
		if !cleanRecordText(160, &f.Name) || strings.ContainsAny(f.Name, `/\:*?"<>|`) || strings.IndexFunc(f.Name, func(r rune) bool { return unicode.IsControl(r) || unicode.Is(unicode.Cf, r) }) >= 0 {
			return invalid
		}
		header, data, ok := strings.Cut(f.Data, ",")
		if !ok {
			return invalid
		}
		if len(data) > base64.StdEncoding.EncodedLen(remaining) {
			return limit
		}
		raw, err := base64.StdEncoding.Strict().DecodeString(data)
		if err != nil || len(raw) == 0 {
			return invalid
		}
		remaining -= len(raw)
		if remaining < 0 {
			return limit
		}
		ext := strings.ToLower(path.Ext(f.Name))
		switch header {
		case "data:application/pdf;base64":
			if ext != ".pdf" || !bytes.HasPrefix(raw, []byte("%PDF-")) || !bytes.HasSuffix(bytes.TrimSpace(raw), []byte("%%EOF")) {
				return invalid
			}
		case "data:image/jpeg;base64", "data:image/png;base64":
			cfg, format, err := image.DecodeConfig(bytes.NewReader(raw))
			if err != nil || cfg.Width < 1 || cfg.Height < 1 || cfg.Width > 8192 || cfg.Height > 8192 || cfg.Width*cfg.Height > 16_000_000 {
				return invalid
			}
			if format == "jpeg" && ext == ".jpg" {
				ext = ".jpeg"
			}
			if ext != "."+format || header != "data:image/"+format+";base64" {
				return invalid
			}
			if _, _, err = image.Decode(bytes.NewReader(raw)); err != nil {
				return invalid
			}
		default:
			return invalid
		}
		f.bytes = raw
		f.Data = ""
	}
	return nil
}

// Return the unmodified report only as an authenticated download. Do not
// render uploaded content in the portal origin, including PDFs.
func (a *app) visitFile(w http.ResponseWriter, r *http.Request) {
	id, visit, file := r.PathValue("id"), r.PathValue("visit"), r.PathValue("file")
	if !recordUUID.MatchString(id) || !recordUUID.MatchString(visit) || !recordUUID.MatchString(file) {
		problem(w, 404, "Report not found.")
		return
	}
	ctx, owner := r.Context(), clinicID(r)
	var data []byte
	var name string
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		err := tx.QueryRow(ctx, `SELECT f.name,f.data FROM niva.visit_files f JOIN niva.visits v ON v.id=f.visit_id AND v.owner_id=f.owner_id AND v.patient_id=f.patient_id
WHERE f.owner_id=$1 AND f.patient_id=$2 AND f.visit_id=$3 AND f.id=$4 AND v.deleted_at IS NULL`, owner, id, visit, file).Scan(&name, &data)
		if err != nil {
			return err
		}
		return audit(ctx, tx, owner, "visit.file.download", file)
	})
	if err != nil {
		dbError(w, err)
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": name}))
	w.Header().Set("Content-Security-Policy", "sandbox; default-src 'none'")
	w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
	w.Write(data)
}
