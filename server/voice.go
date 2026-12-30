package main

import (
	"bytes"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

var microphoneSlot = make(chan struct{}, 1)

// Only mono signed 16-bit PCM at 16 kHz is accepted. Never persist recordings.
func (a *app) transcribe(w http.ResponseWriter, r *http.Request) {
	lang := r.URL.Query().Get("language")
	if (lang != "auto" && lang != "en" && lang != "hi") || r.Header.Get("Content-Type") != "application/octet-stream" {
		problem(w, 400, "Check the language and recording format.")
		return
	}
	select {
	case microphoneSlot <- struct{}{}:
		defer func() { <-microphoneSlot }()
	default:
		problem(w, 429, "Another recording is being transcribed. Please try again.")
		return
	}
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 32*32000))
	if err != nil || len(data) < 8000 || len(data)%2 != 0 {
		problem(w, 400, "Record between one and 30 seconds of speech.")
		return
	}
	root := filepath.Join(os.Getenv("USERPROFILE"), ".niva-clinic", "voice")
	cmd := exec.CommandContext(r.Context(), filepath.Join(root, "env", "Scripts", "python.exe"), "-I", "transcribe.py", filepath.Join(root, "small"), lang)
	cmd.Stdin = bytes.NewReader(data)
	out, err := cmd.Output()
	if err != nil {
		problem(w, 503, "Local transcription is unavailable. Type the entry or try again.")
		return
	}
	transcript := strings.TrimSpace(string(out))
	if transcript == "" {
		problem(w, 422, "No speech detected. Please try again.")
		return
	}
	reply(w, 200, map[string]string{"text": transcript})
}
