package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"github.com/jackc/pgx/v5"
	"golang.org/x/crypto/bcrypt"
	"net"
	"net/http"
	"net/mail"
	"strings"
	"sync"
	"time"
)

type user struct {
	ID    string `json:"-"`
	Email string `json:"email"`
}
type userKey struct{}

func clinicID(r *http.Request) string { return r.Context().Value(userKey{}).(user).ID }
func isLocal(r *http.Request) bool {
	addr, _, _ := net.SplitHostPort(r.RemoteAddr)
	host, _, err := net.SplitHostPort(r.Host)
	if err != nil {
		host = r.Host
	}
	return net.ParseIP(addr).IsLoopback() && (host == "localhost" || host == "127.0.0.1") && r.Header.Get("Forwarded") == "" && r.Header.Get("X-Forwarded-For") == "" && r.Header.Get("X-Forwarded-Host") == ""
}

type loginLimits struct {
	sync.Mutex
	times []time.Time
}

func (l *loginLimits) accept() bool {
	l.Lock()
	defer l.Unlock()
	cutoff := time.Now().Add(-time.Minute)
	for len(l.times) > 0 && l.times[0].Before(cutoff) {
		l.times = l.times[1:]
	}
	if len(l.times) >= 10 {
		return false
	}
	l.times = append(l.times, time.Now())
	return true
}
func digest(token string) []byte { h := sha256.Sum256([]byte(token)); return h[:] }

const sessionName = "niva_session"

func (a *app) cookie(w http.ResponseWriter, token string, age int) {
	http.SetCookie(w, &http.Cookie{Name: sessionName, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, Secure: a.publicHost != "", MaxAge: age})
}
func (a *app) current(r *http.Request) (user, error) {
	var u user
	c, err := r.Cookie(sessionName)
	if err != nil || len(c.Value) != 43 {
		return u, pgx.ErrNoRows
	}
	err = a.db.QueryRow(r.Context(), "SELECT o.id::text,o.email FROM niva.owners o JOIN niva.sessions s ON s.owner_id=o.id WHERE s.digest=$1 AND s.expires_at>now()", digest(c.Value)).Scan(&u.ID, &u.Email)
	return u, err
}
func (a *app) protect(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		u, err := a.current(r)
		if errors.Is(err, pgx.ErrNoRows) {
			problem(w, 401, "Sign in to continue.")
			return
		}
		if err != nil {
			dbError(w, err)
			return
		}
		next(w, r.WithContext(context.WithValue(r.Context(), userKey{}, u)))
	}
}
func (a *app) session(w http.ResponseWriter, r *http.Request) {
	u, err := a.current(r)
	if err == nil {
		reply(w, 200, map[string]any{"user": u})
		return
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		dbError(w, err)
		return
	}
	var empty bool
	if err = a.db.QueryRow(r.Context(), "SELECT NOT EXISTS (SELECT FROM niva.owners)").Scan(&empty); err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, map[string]bool{"setup": empty && a.publicHost == "" && isLocal(r)})
}
func (a *app) logout(w http.ResponseWriter, r *http.Request) {
	if c, err := r.Cookie(sessionName); err == nil {
		if _, err = a.db.Exec(r.Context(), "DELETE FROM niva.sessions WHERE digest=$1", digest(c.Value)); err != nil {
			dbError(w, err)
			return
		}
	}
	a.cookie(w, "", -1)
	reply(w, 200, map[string]bool{"ok": true})
}

func hashed(w http.ResponseWriter, p string) string {
	if len([]rune(strings.TrimSpace(p))) < 12 || len(p) > 72 {
		problem(w, 400, "Use at least 12 characters and at most 72 bytes for your password.")
		return ""
	}
	b, err := bcrypt.GenerateFromPassword([]byte(p), 12)
	if err != nil {
		problem(w, 500, "Could not secure that password.")
		return ""
	}
	return string(b)
}
func (a *app) authenticate(w http.ResponseWriter, r *http.Request) {
	setup := r.URL.Path == "/api/setup"
	if setup && (a.publicHost != "" || !isLocal(r)) {
		problem(w, 403, "Initial setup is only available locally.")
		return
	}
	var c struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if !readJSON(w, r, &c) {
		return
	}
	if !a.limits.accept() {
		problem(w, 429, "Too many attempts. Please wait a minute.")
		return
	}
	c.Email = strings.ToLower(strings.TrimSpace(c.Email))
	ctx := r.Context()
	var u user
	var hash string
	if setup {
		addr, err := mail.ParseAddress(c.Email)
		if err != nil || addr.Address != c.Email || len(c.Email) > 254 {
			problem(w, 400, "Enter a valid email ID.")
			return
		}
		hash = hashed(w, c.Password)
		if hash == "" {
			return
		}
		u = user{Email: c.Email}
	} else {
		err := a.db.QueryRow(ctx, "SELECT id::text,email,password_hash FROM niva.owners LIMIT 1").Scan(&u.ID, &u.Email, &hash)
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			dbError(w, err)
			return
		}
		if bcrypt.CompareHashAndPassword([]byte(hash), []byte(c.Password)) != nil || u.Email != c.Email {
			problem(w, 401, "Email or password is incorrect.")
			return
		}
	}
	token := base64.RawURLEncoding.EncodeToString(randomBytes())
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		if setup {
			if err := tx.QueryRow(ctx, "INSERT INTO niva.owners(email,password_hash) VALUES($1,$2) ON CONFLICT DO NOTHING RETURNING id::text", u.Email, hash).Scan(&u.ID); err != nil {
				return err
			}
		} else {
			if err := tx.QueryRow(ctx, "SELECT id::text FROM niva.owners WHERE id=$1 AND password_hash=$2 FOR SHARE", u.ID, hash).Scan(&u.ID); err != nil {
				return err
			}
		}
		if _, err := tx.Exec(ctx, "DELETE FROM niva.sessions WHERE expires_at<=now()"); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, "INSERT INTO niva.sessions(digest,owner_id,expires_at) VALUES($1,$2,now()+interval '8 hours')", digest(token), u.ID); err != nil {
			return err
		}
		return audit(ctx, tx, u.ID, "session.login", u.ID)
	})
	if errors.Is(err, pgx.ErrNoRows) {
		problem(w, 409, "The account already exists or changed. Please sign in.")
		return
	}
	if err != nil {
		dbError(w, err)
		return
	}
	a.cookie(w, token, 8*3600)
	reply(w, 200, u)
}
func randomBytes() []byte { b := make([]byte, 32); rand.Read(b); return b }
func (a *app) account(w http.ResponseWriter, r *http.Request) {
	var c struct {
		Password    string `json:"password"`
		NewPassword string `json:"newPassword"`
	}
	if !readJSON(w, r, &c) {
		return
	}
	if !a.limits.accept() {
		problem(w, 429, "Please wait a minute.")
		return
	}
	u := r.Context().Value(userKey{}).(user)

	ctx := r.Context()
	var old string
	if err := a.db.QueryRow(ctx, "SELECT password_hash FROM niva.owners WHERE id=$1", u.ID).Scan(&old); err != nil {
		dbError(w, err)
		return
	}
	if bcrypt.CompareHashAndPassword([]byte(old), []byte(c.Password)) != nil {
		problem(w, 400, "Current password is incorrect.")
		return
	}
	hash := hashed(w, c.NewPassword)
	if hash == "" {
		return
	}
	err := pgx.BeginFunc(ctx, a.db, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, "UPDATE niva.owners SET password_hash=$1 WHERE id=$2 AND password_hash=$3", hash, u.ID, old)
		if err != nil {
			return err
		}
		if tag.RowsAffected() != 1 {
			return pgx.ErrNoRows
		}
		if c.NewPassword != "" {
			cookie, _ := r.Cookie(sessionName)
			if _, err = tx.Exec(ctx, "DELETE FROM niva.sessions WHERE owner_id=$1 AND digest<>$2", u.ID, digest(cookie.Value)); err != nil {
				return err
			}
		}
		return audit(ctx, tx, u.ID, "account.update", u.ID)
	})
	if err != nil {
		dbError(w, err)
		return
	}
	reply(w, 200, u)
}
