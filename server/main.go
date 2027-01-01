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
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

var ist = time.FixedZone("IST", 19800)

const displayDateLayout = "02/01/2006"

type app struct {
	db         *pgxpool.Pool
	publicHost string
	render     bool
	limits     loginLimits
	reports    *geminiReports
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
		// TinyASR executes in its own worker. Keep the page's policy unchanged.
		path := r.URL.Path
		if strings.HasPrefix(path, "/assets/tinyWorker-") && strings.HasSuffix(path, ".js") && strings.Count(path, "/") == 2 {
			w.Header().Set("Content-Security-Policy", "default-src 'none'; connect-src 'self'; script-src 'self' 'wasm-unsafe-eval'")
		}
		switch path {
		case "/tinyasr/en-ru-uk.tzf.gz", "/tinyasr/hi-mr-ur.tzf.gz", "/tinyasr/silero_vad.onnx.gz", "/tinyasr/tinyasr.wasm", "/tinyasr/tinyasr-relaxed.wasm":
			_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(3 * time.Minute))
			// The compressed file itself is hashed, then decompressed by the worker.
			w.Header().Set("Content-Type", "application/octet-stream")
			if len(r.URL.Query().Get("v")) == 64 {
				w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
			}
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
		if a.render {
			// Render probes the process over HTTP, independent of its TLS edge.
			// No session, static file, or database access is allowed on this path.
			if r.URL.Path == "/healthz" {
				if r.Method != http.MethodGet && r.Method != http.MethodHead {
					w.Header().Set("Allow", "GET, HEAD")
					w.WriteHeader(http.StatusMethodNotAllowed)
					return
				}
				// Identify the public release that passed the image's voice checks.
				if sha := os.Getenv("RENDER_GIT_COMMIT"); renderCommit.MatchString(sha) {
					w.Header().Set("X-Niva-Revision", sha[:12])
				}
				w.WriteHeader(http.StatusOK)
				return
			}
			if !renderHTTPS(r, a.publicHost) {
				problem(w, 403, "Use the clinic's HTTPS address.")
				return
			}
			w.Header().Set("Strict-Transport-Security", "max-age=31536000")
		}
		if r.Method != "GET" && r.Method != "HEAD" && r.Header.Get("X-Niva") != "1" {
			problem(w, 403, "Use the clinic portal.")
			return
		}
		timeout := 20 * time.Second
		if r.URL.Path == "/api/transcribe" {
			timeout = 50 * time.Second
		} else if r.URL.Path == "/api/consultation-assistant" && a.reports != nil {
			timeout = 42 * time.Second
		}
		ctx, cancel := context.WithTimeout(r.Context(), timeout)
		defer cancel()
		mux.ServeHTTP(w, r.WithContext(ctx))
	}))
}

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	mode, err := serverMode(os.Getenv)
	if err != nil {
		log.Fatal(err)
	}
	cfg, err := databaseConfig(os.Getenv("DATABASE_URL"), mode.render)
	if err != nil {
		log.Fatal(err)
	}
	db, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		log.Fatal("Cannot initialize database pool")
	}
	defer db.Close()
	var ready bool
	if err = db.QueryRow(ctx, "SELECT EXISTS(SELECT FROM niva.owners)").Scan(&ready); err != nil {
		log.Fatal("Cannot read niva.owners. Check database access, certificate and schema.")
	}
	if err := mode.checkOwner(ready); err != nil {
		log.Fatal(err)
	}
	reports, err := configureReports(os.Getenv)
	if err != nil {
		log.Fatal(err)
	}
	a := &app{db: db, publicHost: mode.publicHost, render: mode.render, reports: reports}
	dir := os.Getenv("WEB_DIST")
	if dir == "" {
		dir = "../client/dist"
	}
	if _, err = os.Stat(filepath.Join(dir, "index.html")); err != nil {
		log.Fatal("Build the React app before starting the server.")
	}
	srv := &http.Server{Addr: mode.addr, Handler: a.handler(dir), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second, WriteTimeout: 65 * time.Second, IdleTimeout: 60 * time.Second}
	go a.runReminders(ctx)
	log.Printf("Niva listening on %s", mode.addr)
	if err = serveUntilStopped(ctx, srv); err != nil {
		log.Fatal(err)
	}
}

// ListenAndServe returns as soon as Shutdown closes the listener. Wait for
// Shutdown to drain existing requests before the deferred db.Close runs.
func serveUntilStopped(ctx context.Context, srv *http.Server) error {
	done := make(chan error, 1)
	go func() { done <- srv.ListenAndServe() }()
	select {
	case err := <-done:
		return err
	case <-ctx.Done():
		timeout, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		if err := srv.Shutdown(timeout); err != nil {
			_ = srv.Close()
			return err
		}
		if err := <-done; !errors.Is(err, http.ErrServerClosed) {
			return err
		}
		return nil
	}
}
