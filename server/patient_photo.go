package main

import (
	"bytes"
	"encoding/base64"
	"errors"
	"image/jpeg"
	"net/http"
	"strings"

	"github.com/jackc/pgx/v5"
)

const (
	photoLimit  = 512 << 10
	photoEdge   = 512
	photoPrefix = "data:image/jpeg;base64,"
)

// The browser scales the photo before upload. Check dimensions before decoding,
// then re-encode only the pixels so metadata and trailing data are discarded.
func normalizePatientPhoto(value string) ([]byte, error) {
	invalid := errors.New("Choose a valid patient photo.")
	encoded, ok := strings.CutPrefix(value, photoPrefix)
	if !ok || len(encoded) > base64.StdEncoding.EncodedLen(photoLimit) {
		return nil, invalid
	}
	data, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil || len(data) > photoLimit {
		return nil, invalid
	}
	cfg, err := jpeg.DecodeConfig(bytes.NewReader(data))
	if err != nil || cfg.Width < 1 || cfg.Height < 1 || cfg.Width > photoEdge || cfg.Height > photoEdge {
		return nil, invalid
	}
	img, err := jpeg.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, invalid
	}
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: 90}); err != nil || buf.Len() > photoLimit {
		return nil, invalid
	}
	return buf.Bytes(), nil
}

func (a *app) patientPhoto(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !recordUUID.MatchString(id) {
		recordError(w, pgx.ErrNoRows)
		return
	}
	var data []byte
	err := a.db.QueryRow(r.Context(), `
		SELECT photo FROM niva.patients
		WHERE owner_id=$1 AND id=$2 AND photo IS NOT NULL`, clinicID(r), id).Scan(&data)
	if err != nil {
		dbError(w, err)
		return
	}
	w.Header().Set("Content-Type", "image/jpeg")
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
	w.Write(data)
}
