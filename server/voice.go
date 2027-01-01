package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

var microphoneSlot = make(chan struct{}, 1)

const voiceRate = 16000

// whisper-cli reads a WAV stream from "-" while the local Windows worker
// expects raw PCM. Stream the header separately to avoid copying the audio.
func voiceWAV(pcm []byte) io.Reader {
	var header [44]byte
	le := binary.LittleEndian
	copy(header[:], "RIFF")
	le.PutUint32(header[4:], uint32(len(pcm)+36))
	copy(header[8:], "WAVEfmt ")
	le.PutUint32(header[16:], 16) // PCM format chunk
	le.PutUint16(header[20:], 1)  // uncompressed PCM
	le.PutUint16(header[22:], 1)  // mono
	le.PutUint32(header[24:], voiceRate)
	le.PutUint32(header[28:], voiceRate*2)
	le.PutUint16(header[32:], 2) // bytes per frame
	le.PutUint16(header[34:], 16)
	copy(header[36:], "data")
	le.PutUint32(header[40:], uint32(len(pcm)))
	return io.MultiReader(bytes.NewReader(header[:]), bytes.NewReader(pcm))
}

// Whisper normally encodes 30 seconds even for a single word. Its encoder
// advances by 20 ms per position. Keep three seconds of headroom and a
// conservative minimum for short phrases, rounding up to whole 64-frame
// blocks. At the model limit keep the full window and all input samples.
func voiceAudioContext(pcmBytes int) int {
	const bytesPerFrame = voiceRate * 2 / 50
	const padding = 3 * 50
	frames := (pcmBytes + bytesPerFrame - 1) / bytesPerFrame
	return min(1500, max(768, (frames+padding+63)/64*64))
}

func voiceCommand(ctx context.Context, platform, language string, pcm []byte) *exec.Cmd {
	if platform == "linux" {
		// Bundled whisper.cpp v1.8.2 and Silero. Each invocation is scoped
		// to the request deadline and receives no database or provider keys.
		cmd := exec.CommandContext(ctx, "/opt/voice/whisper-cli",
			"-m", "/opt/voice/tiny.bin", "-l", language,
			"-t", "1", "-bs", "1", "-bo", "1", "-nf", "-np", "-nt",
			"-ac", strconv.Itoa(voiceAudioContext(len(pcm))),
			"--vad", "-vm", "/opt/voice/silero.bin", "-vspd", "150", "-vsd", "600", "-vp", "200",
			// With stdin, whisper.cpp disables the usual segment callback.
			// Request plain text on stdout explicitly, without creating files.
			"-otxt", "-of", "-", "-f", "-")
		cmd.Env = []string{"LC_ALL=C.UTF-8"}
		cmd.Stdin = voiceWAV(pcm)
		return cmd
	}
	root := filepath.Join(os.Getenv("USERPROFILE"), ".niva-clinic", "voice")
	cmd := exec.CommandContext(ctx, filepath.Join(root, "env", "Scripts", "python.exe"), "-I", "transcribe.py", filepath.Join(root, "small"), language)
	cmd.Stdin = bytes.NewReader(pcm)
	return cmd
}

// Only mono signed 16-bit PCM at 16 kHz is accepted. Never persist recordings.
func (a *app) transcribe(w http.ResponseWriter, r *http.Request) {
	transcribeRecording(w, r, (*exec.Cmd).Output)
}

func transcribeRecording(w http.ResponseWriter, r *http.Request, run func(*exec.Cmd) ([]byte, error)) {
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
	// Leave room for media recorder padding beyond the 30-second UI timer.
	started := time.Now()
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 32*voiceRate*2))
	if err != nil || len(data) < 8000 || len(data)%2 != 0 {
		problem(w, 400, "Record between one and 30 seconds of speech.")
		return
	}
	received := time.Now()
	cmd := voiceCommand(r.Context(), runtime.GOOS, lang, data)
	cmd.Stderr = io.Discard
	out, err := run(cmd)
	// Expose durations only, without logging recordings or transcripts.
	w.Header().Set("Server-Timing", fmt.Sprintf("upload;dur=%d, whisper;dur=%d",
		received.Sub(started).Milliseconds(), time.Since(received).Milliseconds()))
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
