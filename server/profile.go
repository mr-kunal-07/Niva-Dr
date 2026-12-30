package main

import (
	"bytes"
	"encoding/base64"
	"errors"
	"image"
	_ "image/jpeg"
	"image/png"
	"net/http"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
	"golang.org/x/image/draw"
	_ "golang.org/x/image/webp"
)

const (
	logoLimit = 2 << 20
	logoEdge  = 384
)

type profileResponse struct {
	WhatsApp string `json:"whatsappNumber"`
	Name     string `json:"clinicName"`
	Logo     string `json:"logo"`
	Version  int64  `json:"version"`
}

const profileColumns = "clinic_name, clinic_logo, profile_version, whatsapp_number"

func scanProfile(row pgx.Row) (profileResponse, error) {
	var p profileResponse
	var data []byte
	err := row.Scan(&p.Name, &data, &p.Version, &p.WhatsApp)
	if len(data) > 0 {
		p.Logo = "data:image/png;base64," + base64.StdEncoding.EncodeToString(data)
	}
	return p, err
}

func (a *app) clinicProfile(w http.ResponseWriter, r *http.Request) {
	p, err := scanProfile(a.db.QueryRow(r.Context(), "SELECT "+profileColumns+" FROM niva.owners WHERE id=$1", clinicID(r)))
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, p)
}

// Decode only supported raster formats, then save a bounded PNG without the
// original filename, embedded metadata or any data after the image.
func normalizeLogo(data []byte) ([]byte, error) {
	invalid := errors.New("Choose a valid PNG, JPEG or WebP logo.")
	if len(data) > logoLimit {
		return nil, errors.New("The logo must be 2 MB or smaller.")
	}
	cfg, format, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil || (format != "jpeg" && format != "png" && format != "webp") || cfg.Width < 1 || cfg.Height < 1 {
		return nil, invalid
	}
	if cfg.Width > 4096 || cfg.Height > 4096 {
		return nil, errors.New("Choose a logo up to 4096 pixels wide and tall.")
	}
	src, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, invalid
	}
	longest := max(cfg.Width, cfg.Height)
	if longest > logoEdge {
		dst := image.NewNRGBA(image.Rect(0, 0, max(1, cfg.Width*logoEdge/longest), max(1, cfg.Height*logoEdge/longest)))
		draw.ApproxBiLinear.Scale(dst, dst.Bounds(), src, src.Bounds(), draw.Src, nil)
		src = dst
	}
	var buf bytes.Buffer
	if err = png.Encode(&buf, src); err != nil || buf.Len() > 1<<20 {
		return nil, invalid
	}
	return buf.Bytes(), nil
}

type profileChange struct {
	whatsapp   *string
	name       string
	version    int64
	changeLogo bool
	logo       []byte
}

func readProfileChange(w http.ResponseWriter, r *http.Request) (profileChange, error) {
	var in profileChange
	r.Body = http.MaxBytesReader(w, r.Body, logoLimit+65536)
	if err := r.ParseMultipartForm(logoLimit + 65536); err != nil {
		return in, errors.New("Check the form and choose a logo up to 2 MB.")
	}
	defer r.MultipartForm.RemoveAll()
	values := r.MultipartForm.Value
	if len(values["clinicName"]) != 1 || len(values["version"]) != 1 {
		return in, errors.New("Reload your profile and try again.")
	}
	v, err := strconv.ParseInt(values["version"][0], 10, 64)
	if err != nil || v < 0 {
		return in, errors.New("Invalid profile version.")
	}
	in.version = v
	if r.PostForm.Has("whatsappNumber") {
		number := stripPhoneFormat.Replace(strings.TrimSpace(r.PostForm.Get("whatsappNumber")))
		if match := localPhone.FindStringSubmatch(number); match != nil {
			number = "+91" + match[1]
		}
		if number != "" && (!recordPhone.MatchString(number) || (strings.HasPrefix(number, "+91") && len(number) != 13)) {
			return in, errors.New("Enter a 10-digit Indian WhatsApp number or include the international country code.")
		}
		in.whatsapp = &number
	}
	in.name = strings.TrimSpace(values["clinicName"][0])
	if !utf8.ValidString(in.name) || utf8.RuneCountInString(in.name) > 100 || strings.IndexFunc(in.name, unicode.IsControl) != -1 {
		return in, errors.New("Use a single line of up to 100 characters for the clinic name.")
	}
	files := r.MultipartForm.File["logo"]
	remove := r.PostForm.Get("removeLogo") == "true"
	if len(files) > 1 || (remove && len(files) > 0) {
		return in, errors.New("Choose a single logo or remove the current one.")
	}
	in.changeLogo = remove || len(files) > 0
	if len(files) == 1 {
		if files[0].Size > logoLimit {
			return in, errors.New("The logo must be 2 MB or smaller.")
		}
		file, err := files[0].Open()
		if err != nil {
			return in, errors.New("Cannot read this logo.")
		}
		defer file.Close()
		var buf bytes.Buffer
		if _, err = buf.ReadFrom(file); err != nil {
			return in, errors.New("Cannot read this logo.")
		}
		in.logo, err = normalizeLogo(buf.Bytes())
		if err != nil {
			return in, err
		}
	}
	return in, nil
}

func (a *app) saveClinicProfile(w http.ResponseWriter, r *http.Request) {
	in, err := readProfileChange(w, r)
	if err != nil {
		problem(w, 400, err.Error())
		return
	}
	owner, ctx := clinicID(r), r.Context()
	var saved profileResponse
	err = pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		var updateErr error
		saved, updateErr = scanProfile(tx.QueryRow(ctx, `
   UPDATE niva.owners SET clinic_name=$1,
    clinic_logo=CASE WHEN $2 THEN $3::bytea ELSE clinic_logo END,
    whatsapp_number=coalesce($6::text,whatsapp_number),profile_version=profile_version+1
   WHERE id=$4 AND profile_version=$5 RETURNING `+profileColumns,
			in.name, in.changeLogo, in.logo, owner, in.version, in.whatsapp))
		if updateErr != nil {
			return updateErr
		}
		return audit(ctx, tx, owner, "profile.update", owner)
	})
	if errors.Is(err, pgx.ErrNoRows) {
		problem(w, 409, "This profile was updated on another device. Reload before saving.")
		return
	}
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, saved)
}
