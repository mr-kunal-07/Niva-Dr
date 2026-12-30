package main

import (
	"context"
	"encoding/json"
	"errors"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"time"
)

var ist = time.FixedZone("IST", 19800)

const displayDateLayout = "02/01/2006"

type app struct {
	db         *pgxpool.Pool
	publicHost string
	limits     loginLimits
}

func reply(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}
func problem(w http.ResponseWriter, status int, msg string) {
	reply(w, status, map[string]string{"error": msg})
}
func readJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	return readJSONLimit(w, r, v, 65536)
}
func readJSONLimit(w http.ResponseWriter, r *http.Request, v any, limit int64) bool {
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	d.DisallowUnknownFields()
	if d.Decode(v) != nil || d.Decode(&struct{}{}) != io.EOF {
		problem(w, 400, "Check the form values and try again.")
		return false
	}
	return true
}
func dbError(w http.ResponseWriter, err error) {
	if errors.Is(err, pgx.ErrNoRows) {
		problem(w, 404, "Record not found.")
		return
	}
	var pg *pgconn.PgError
	if errors.As(err, &pg) {
		log.Println("Database error", pg.Code)
	}
	if errors.Is(err, context.DeadlineExceeded) {
		log.Print("Query timed out")
	}
	problem(w, 503, "The database is unavailable. Please try again.")
}
func audit(ctx context.Context, tx pgx.Tx, owner, action, target string) error {
	_, err := tx.Exec(ctx, "INSERT INTO niva.audit_log(owner_id,action,target) VALUES($1,$2,$3)", owner, action, target)
	return err
}

func (a *app) handler(dir string) http.Handler {
	mux := http.NewServeMux()
	a.registerAppointments(mux)
	a.registerConsultations(mux)
	mux.HandleFunc("GET /api/session", a.session)
	mux.HandleFunc("POST /api/setup", a.authenticate)
	mux.HandleFunc("POST /api/login", a.authenticate)
	mux.HandleFunc("POST /api/logout", a.logout)
	for pattern, handler := range map[string]http.HandlerFunc{
		"PUT /api/account":                         a.account,
		"GET /api/android/Niva-Clinic.apk":         androidInstaller(filepath.Join(dir, "..", "..", "mobile apk", "Niva-Clinic.apk")),
		"GET /api/profile":                         a.clinicProfile,
		"PUT /api/profile":                         a.saveClinicProfile,
		"GET /api/dashboard":                       a.dashboard,
		"GET /api/follow-ups":                      a.followUpList,
		"GET /api/patients":                        a.patients,
		"POST /api/patients":                       a.patients,
		"GET /api/patients/{id}":                   a.patient,
		"PUT /api/patients/{id}":                   a.patient,
		"DELETE /api/patients/{id}":                a.deletePatient,
		"GET /api/patients/{id}/photo":             a.patientPhoto,
		"POST /api/patients/{id}/visits":           a.addVisit,
		"DELETE /api/patients/{id}/visits/{visit}": a.deleteVisit,
		"POST /api/transcribe":                     a.transcribe,
		"GET /api/reminders":                       a.reminders,
		"POST /api/reminders":                      a.reminders,
		"PATCH /api/reminders/{id}":                a.updateReminder,
	} {
		mux.HandleFunc(pattern, a.protect(handler))
	}
	mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) { problem(w, 404, "Unknown endpoint.") })
	assets := http.FileServer(http.Dir(dir))
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			http.Error(w, "Method not allowed", 405)
			return
		}
		if strings.Contains(r.URL.Path, ".") {
			assets.ServeHTTP(w, r)
			return
		}
		http.ServeFile(w, r, filepath.Join(dir, "index.html"))
	})
	return http.NewCrossOriginProtection().Handler(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'self'; form-action 'self'; object-src 'none'")
		w.Header().Set("Cache-Control", "no-store")
		if a.publicHost != "" && !strings.EqualFold(r.Host, a.publicHost) || a.publicHost == "" && !isLocal(r) {
			problem(w, 403, "This portal is restricted to its configured host.")
			return
		}
		if r.Method != "GET" && r.Method != "HEAD" && r.Header.Get("X-Niva") != "1" {
			problem(w, 403, "Use the clinic portal.")
			return
		}
		timeout := 20 * time.Second
		if r.URL.Path == "/api/transcribe" {
			timeout = 50 * time.Second
		}
		ctx, cancel := context.WithTimeout(r.Context(), timeout)
		defer cancel()
		mux.ServeHTTP(w, r.WithContext(ctx))
	}))
}

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	cfg, err := pgxpool.ParseConfig(os.Getenv("DATABASE_URL"))
	if err != nil {
		log.Fatal("Invalid database configuration")
	}
	c := cfg.ConnConfig
	if c.Host != "127.0.0.1" && c.Host != "localhost" && (c.TLSConfig == nil || c.TLSConfig.InsecureSkipVerify || len(c.Fallbacks) > 0) {
		log.Fatal("Remote databases require sslmode=verify-full and the Supabase root certificate")
	}
	cfg.MaxConns = 6
	c.ConnectTimeout = 10 * time.Second
	db, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		log.Fatal("Cannot initialize database pool")
	}
	defer db.Close()
	var ready bool
	if err = db.QueryRow(ctx, "SELECT EXISTS(SELECT FROM niva.owners)").Scan(&ready); err != nil {
		log.Fatal("Cannot read niva.owners. Check database access, certificate and schema.")
	}
	a := &app{db: db}
	if origin := os.Getenv("PUBLIC_ORIGIN"); origin != "" {
		u, err := url.Parse(origin)
		if err != nil || u.Scheme != "https" || u.Host == "" || u.Path != "" || !ready {
			log.Fatal("Finish local account setup before enabling an HTTPS origin (no trailing slash).")
		}
		a.publicHost = u.Host
	}
	port := os.Getenv("PORT")
	if port == "" {
		port = "8787"
	}
	dir := os.Getenv("WEB_DIST")
	if dir == "" {
		dir = "../client/dist"
	}
	if _, err = os.Stat(filepath.Join(dir, "index.html")); err != nil {
		log.Fatal("Build the React app before starting the server.")
	}
	srv := &http.Server{Addr: "127.0.0.1:" + port, Handler: a.handler(dir), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second, WriteTimeout: 65 * time.Second, IdleTimeout: 60 * time.Second}
	go a.runReminders(ctx)
	go func() {
		<-ctx.Done()
		timeout, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		srv.Shutdown(timeout)
	}()
	log.Printf("Niva ready at http://127.0.0.1:%s", port)
	if err = srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatal(err)
	}
}
