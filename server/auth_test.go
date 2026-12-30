package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAPIBoundaries(t *testing.T) {
	a := &app{}
	handler := a.handler(t.TempDir())
	for _, test := range []struct {
		method, path, body string
		browser            bool
		status             int
	}{
		{"GET", "/api/patients", "", true, 401},
		{"GET", "/api/patients/10101010-0000-0000-0000-101010101010/photo", "", true, 401},
		{"GET", "/api/reminders", "", true, 401},
		{"GET", "/api/dashboard", "", true, 401},
		{"GET", "/api/profile", "", true, 401},
		{"GET", "/api/android/Niva-Clinic.apk", "", true, 401},
		{"HEAD", "/api/android/Niva-Clinic.apk", "", true, 401},
		{"GET", "/api/android/Niva-Clinic-Flutter.zip", "", true, 404},
		{"PUT", "/api/profile", "", true, 401},
		{"PUT", "/api/profile", "", false, 403},
		{"POST", "/api/setup", "{}", false, 403},
		{"POST", "/api/setup", `{"name":"unused","email":"sample@example.test"}`, true, 400},
		{"POST", "/api/setup", `{"email":"sample@example.test","password":"short"}`, true, 400},
		{"GET", "/api/missing", "", true, 404},
	} {
		r := httptest.NewRequest(test.method, "http://127.0.0.1:8787"+test.path, strings.NewReader(test.body))
		r.RemoteAddr = "127.0.0.1:10000"
		if test.browser {
			r.Header.Set("X-Niva", "1")
		}
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		if w.Code != test.status || w.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("%s received %d instead of %d", test.path, w.Code, test.status)
		}
	}
}
func TestNoRemoteBootstrap(t *testing.T) {
	a := &app{publicHost: "clinic.example.test"}
	req := httptest.NewRequest("POST", "https://clinic.example.test/api/setup", nil)
	req.Header.Set("X-Niva", "1")
	resp := httptest.NewRecorder()
	a.handler(t.TempDir()).ServeHTTP(resp, req)
	if resp.Code != http.StatusForbidden {
		t.Fatal("Must set up owner locally")
	}
	w := httptest.NewRecorder()
	a.cookie(w, "test", 60)
	c := w.Result().Cookies()[0]
	if !c.HttpOnly || !c.Secure || c.SameSite != http.SameSiteStrictMode {
		t.Fatal("Unsafe public cookie")
	}
}
