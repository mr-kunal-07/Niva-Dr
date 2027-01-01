package main

import (
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestTinyASRStaticPolicy(t *testing.T) {
	dir := t.TempDir()
	host := "sample-clinic.onrender.com"
	h := (&app{publicHost: host, render: true}).handler(dir)
	for _, tc := range []struct {
		path        string
		cache, wasm bool
	}{
		{"assets/tinyWorker-123.js", false, true},
		{"assets/index-123.js", false, false},
		{"tinyasr/microphone.js", false, false},
		{"tinyasr/tinyasr.wasm", true, false},
		{"tinyasr/tinyasr-relaxed.wasm", true, false},
		{"tinyasr/en-ru-uk.tzf.gz", true, false},
		{"tinyasr/hi-mr-ur.tzf.gz", true, false},
		{"tinyasr/silero_vad.onnx.gz", true, false},
		{"tinyasr/unrelated.gz", false, false},
	} {
		file := filepath.Join(dir, tc.path)
		if err := os.MkdirAll(filepath.Dir(file), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(file, []byte("sample"), 0600); err != nil {
			t.Fatal(err)
		}
		r := httptest.NewRequest("GET", "https://"+host+"/"+tc.path+"?v="+strings.Repeat("a", 64), nil)
		r.Header.Set("X-Forwarded-Proto", "https")
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		header := w.Header()
		if w.Code != 200 || w.Body.String() != "sample" {
			t.Errorf("%s: %d", tc.path, w.Code)
		}
		if strings.Contains(header.Get("Content-Security-Policy"), "wasm-unsafe-eval") != tc.wasm {
			t.Errorf("%s: unexpected CSP", tc.path)
		}
		if strings.Contains(header.Get("Cache-Control"), "immutable") != tc.cache || header.Get("Content-Encoding") != "" {
			t.Errorf("%s: invalid cache policy or double compression", tc.path)
		}
	}
}
