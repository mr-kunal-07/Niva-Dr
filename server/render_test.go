package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func renderEnv() map[string]string {
	return map[string]string{
		"RENDER": "true", "PORT": "10000",
		"RENDER_EXTERNAL_HOSTNAME": "sample-clinic.onrender.com",
		"RENDER_EXTERNAL_URL":      "https://sample-clinic.onrender.com",
	}
}

func TestDeploymentMode(t *testing.T) {
	env := map[string]string{}
	read := func(key string) string { return env[key] }
	local, err := serverMode(read)
	if err != nil || local.addr != "127.0.0.1:8787" || local.render || local.publicHost != "" || local.checkOwner(false) != nil {
		t.Fatal("local bootstrap must remain loopback only")
	}
	env["PUBLIC_ORIGIN"] = "https://clinic.example.test:8443"
	env["PORT"] = "12345"
	proxy, err := serverMode(read)
	if err != nil || proxy.addr != "127.0.0.1:12345" || proxy.render || proxy.publicHost != "clinic.example.test:8443" || proxy.checkOwner(false) == nil {
		t.Fatal("local reverse proxy must still enforce owner and origin")
	}
	env = renderEnv()
	d, err := serverMode(read)
	if err != nil || !d.render || d.addr != "0.0.0.0:10000" || d.publicHost != env["RENDER_EXTERNAL_HOSTNAME"] || d.checkOwner(false) == nil || d.checkOwner(true) != nil {
		t.Fatal("incorrect Render public binding or setup check")
	}
	for _, tc := range []struct{ key, value string }{
		{"PORT", ""}, {"PORT", "0"}, {"PORT", "65536"}, {"PORT", "127.0.0.1:443"},
		{"RENDER_EXTERNAL_URL", ""}, {"RENDER_EXTERNAL_HOSTNAME", ""},
		{"RENDER_EXTERNAL_URL", "http://sample-clinic.onrender.com"},
		{"RENDER_EXTERNAL_URL", "https://sample-clinic.onrender.com@other.example"},
		{"RENDER_EXTERNAL_URL", "https://sample-clinic.onrender.com/"},
		{"PUBLIC_ORIGIN", "https://other.example"},
	} {
		env = renderEnv()
		env[tc.key] = tc.value
		if _, err := serverMode(read); err == nil {
			t.Errorf("accepted invalid %s %q", tc.key, tc.value)
		}
	}
	env["PUBLIC_ORIGIN"] = ""
	env["RENDER_EXTERNAL_HOSTNAME"] = "localhost"
	env["RENDER_EXTERNAL_URL"] = "https://localhost"
	if _, err := serverMode(read); err == nil {
		t.Fatal("accepted invalid Render hostname")
	}
}

func TestRenderHTTP(t *testing.T) {
	t.Setenv("RENDER_GIT_COMMIT", strings.Repeat("abcde", 8))
	const host = "sample-clinic.onrender.com"
	a := &app{publicHost: host, render: true}
	h := a.handler(t.TempDir())
	for _, tc := range []struct {
		method, path, host, proto, origin string
		status                            int
	}{
		{"GET", "/healthz", host, "", "", 200},
		{"GET", "/healthz", "other.example", "https", "", 403},
		{"POST", "/healthz", host, "https", "", 405},
		{"GET", "/api/dashboard", host, "", "", 403},
		{"GET", "/api/dashboard", host, "http", "", 403},
		{"GET", "/api/dashboard", host, "http,https", "", 403},
		{"GET", "/api/dashboard", "other.example", "https", "", 403},
		{"GET", "/api/dashboard", host, "https", "http://" + host, 403},
		{"GET", "/api/dashboard", host, "https", "https://" + host, 401},
		{"GET", "/api/android/Niva-Clinic.apk", host, "https", "", 401},
		{"POST", "/api/setup", host, "https", "", 403},
	} {
		r := httptest.NewRequest(tc.method, "http://"+tc.host+tc.path, nil)
		r.Header.Set("X-Niva", "1")
		r.Header.Set("X-Forwarded-Host", host)
		if tc.proto != "" {
			r.Header.Set("X-Forwarded-Proto", tc.proto)
		}
		if tc.origin != "" {
			r.Header.Set("Origin", tc.origin)
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != tc.status {
			t.Errorf("%+v got %d", tc, w.Code)
		}
		if tc.status == 200 && (w.Body.Len() != 0 || w.Header().Get("Set-Cookie") != "" || w.Header().Get("Cache-Control") != "no-store") {
			t.Error("health should not include session or application data")
		}
		if got := w.Header().Get("X-Niva-Revision"); tc.status == 200 && got != "abcdeabcdeab" || tc.status != 200 && got != "" {
			t.Errorf("unexpected build revision on %s: %q", tc.path, got)
		}
		if tc.status == 401 && w.Header().Get("Strict-Transport-Security") == "" {
			t.Error("missing HSTS")
		}
	}
	w := httptest.NewRecorder()
	a.cookie(w, "test", 10)
	c := w.Result().Cookies()[0]
	if !c.Secure || !c.HttpOnly || c.SameSite != http.SameSiteStrictMode || c.Domain != "" {
		t.Error("expected a secure host-only session cookie")
	}
}

func TestRenderDatabaseConfig(t *testing.T) {
	// Only parse synthetic connection strings, never connect.
	for _, key := range []string{"PGSSLROOTCERT", "PGSSLCERT", "PGSSLKEY", "PGSERVICE", "PGSERVICEFILE", "PGHOSTADDR"} {
		t.Setenv(key, "")
	}
	const dsn = "postgresql://sample:synthetic@sample.pooler.supabase.com:5432/postgres?sslmode=verify-full"
	cfg, err := databaseConfig(dsn, true)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.MaxConns != 3 || cfg.ConnConfig.TLSConfig == nil || cfg.ConnConfig.TLSConfig.InsecureSkipVerify || cfg.ConnConfig.TLSConfig.ServerName != "sample.pooler.supabase.com" {
		t.Fatal("expected a small session pool with verified remote TLS")
	}
	for _, bad := range []string{"", "postgres://localhost/test?sslmode=disable", strings.Replace(dsn, "verify-full", "require", 1), strings.Replace(dsn, "5432", "6543", 1), strings.Replace(dsn, "5432", "invalid", 1)} {
		if _, err := databaseConfig(bad, true); err == nil || strings.Contains(err.Error(), "synthetic") {
			t.Error("invalid database configuration accepted or sensitive error exposed")
		}
	}
	local, err := databaseConfig("postgresql://sample:synthetic@127.0.0.1:5432/test?sslmode=disable", false)
	if err != nil || local.MaxConns != 6 {
		t.Fatal("changed loopback development mode")
	}
}

func TestShutdownBeforeListening(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	done := make(chan error, 1)
	go func() { done <- serveUntilStopped(ctx, &http.Server{Addr: "127.0.0.1:0"}) }()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("shutdown did not complete")
	}
}
