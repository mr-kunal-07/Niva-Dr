package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestVoiceAudioContext(t *testing.T) {
	for _, tc := range []struct{ bytes, want int }{
		{8000, 768},
		{32000, 768},
		{618 * 640, 768}, // 12.36 seconds plus three seconds of padding
		{618*640 + 2, 832},
		{15 * 32000, 960},
		{20 * 32000, 1152},
		{27 * 32000, 1500},
		{30 * 32000, 1500},
		{32 * 32000, 1500},
	} {
		if got := voiceAudioContext(tc.bytes); got != tc.want {
			t.Errorf("context for %d bytes = %d, want %d", tc.bytes, got, tc.want)
		}
	}
}

func TestVoiceCommands(t *testing.T) {
	t.Setenv("USERPROFILE", "test profile")
	pcm := bytes.Repeat([]byte{0, 128, 255, 127}, 8000)
	for _, lang := range []string{"en", "hi", "auto"} {
		t.Run(lang, func(t *testing.T) {
			linux := voiceCommand(t.Context(), "linux", lang, pcm)
			want := []string{"/opt/voice/whisper-cli", "-m", "/opt/voice/tiny.bin", "-l", lang,
				"-t", "1", "-bs", "1", "-bo", "1", "-nf", "-np", "-nt", "-ac", "768",
				"--vad", "-vm", "/opt/voice/silero.bin", "-vspd", "150", "-vsd", "600", "-vp", "200", "-otxt", "-of", "-", "-f", "-"}
			if linux.Path != want[0] || !slices.Equal(linux.Args, want) || !slices.Equal(linux.Env, []string{"LC_ALL=C.UTF-8"}) {
				t.Fatal("expected bundled CPU-only transcription from stdin with speech detection")
			}
			wav, err := io.ReadAll(linux.Stdin)
			if err != nil || len(wav) != 44+len(pcm) || !bytes.Equal(wav[44:], pcm) {
				t.Fatal("WAV wrapper changed the PCM")
			}
			le := binary.LittleEndian
			if string(wav[:4]) != "RIFF" || string(wav[8:16]) != "WAVEfmt " || string(wav[36:40]) != "data" ||
				le.Uint32(wav[4:]) != 32036 || le.Uint32(wav[16:]) != 16 || le.Uint16(wav[20:]) != 1 ||
				le.Uint16(wav[22:]) != 1 || le.Uint32(wav[24:]) != 16000 || le.Uint32(wav[28:]) != 32000 ||
				le.Uint16(wav[32:]) != 2 || le.Uint16(wav[34:]) != 16 || le.Uint32(wav[40:]) != 32000 {
				t.Fatal("expected a RIFF WAV header for one second of mono 16 kHz int16 samples")
			}

			windows := voiceCommand(t.Context(), "windows", lang, pcm)
			root := filepath.Join("test profile", ".niva-clinic", "voice")
			want = []string{filepath.Join(root, "env", "Scripts", "python.exe"), "-I", "transcribe.py", filepath.Join(root, "small"), lang}
			body, err := io.ReadAll(windows.Stdin)
			if err != nil || !bytes.Equal(body, pcm) || windows.Path != want[0] || !slices.Equal(windows.Args, want) {
				t.Fatal("Windows must use the existing offline Python worker with raw PCM")
			}
		})
	}
}

func voiceRequest(lang, mime string, n int) *http.Request {
	r := httptest.NewRequest(http.MethodPost, "/api/transcribe?language="+lang, bytes.NewReader(make([]byte, n)))
	r.Header.Set("Content-Type", mime)
	return r
}

func TestVoiceEndpoint(t *testing.T) {
	const mime = "application/octet-stream"
	timings := regexp.MustCompile(`^upload;dur=[0-9]+, whisper;dur=[0-9]+$`)
	for _, tc := range []struct {
		name, lang, contentType string
		size, status            int
		output, expected        string
		err                     error
	}{
		{"missing language", "", mime, 8000, 400, "", "", nil},
		{"invalid language", "hi%20-f", mime, 8000, 400, "", "", nil},
		{"wrong encoding", "hi", "audio/wav", 8000, 400, "", "", nil},
		{"empty", "en", mime, 0, 400, "", "", nil},
		{"too short", "auto", mime, 7998, 400, "", "", nil},
		{"incomplete sample", "auto", mime, 8001, 400, "", "", nil},
		{"over limit", "hi", mime, 32*32000 + 2, 400, "", "", nil},
		{"minimum", "en", mime, 8000, 200, "   Test \n", "Test", nil},
		{"thirty seconds", "hi", mime, 30 * 32000, 200, " नमस्ते \n", "नमस्ते", nil},
		{"with recorder padding", "auto", mime, 32 * 32000, 200, "  One\nTwo ", "One\nTwo", nil},
		{"silence", "en", mime, 32000, 422, "\n \t", "", nil},
		{"failed worker", "auto", mime, 32000, 503, "private output", "", errors.New("private diagnostic")},
		{"timed out", "en", mime, 32000, 503, "private partial", "", context.DeadlineExceeded},
	} {
		t.Run(tc.name, func(t *testing.T) {
			calls := 0
			res := httptest.NewRecorder()
			transcribeRecording(res, voiceRequest(tc.lang, tc.contentType, tc.size), func(cmd *exec.Cmd) ([]byte, error) {
				calls++
				if cmd.Stderr != io.Discard || cmd.Cancel == nil || !slices.Contains(cmd.Args, tc.lang) {
					t.Fatal("worker must use request cancellation, the selected language and private diagnostics")
				}
				return []byte(tc.output), tc.err
			})
			if res.Code != tc.status || calls > 1 || (calls == 0) != (tc.status == 400) {
				t.Fatalf("got HTTP %d, called worker %d times", res.Code, calls)
			}
			timing := res.Header().Get("Server-Timing")
			if (calls == 0 && timing != "") || (calls == 1 && !timings.MatchString(timing)) {
				t.Errorf("unexpected timing header %q", timing)
			}
			var response map[string]string
			if err := json.Unmarshal(res.Body.Bytes(), &response); err != nil || len(response) != 1 ||
				response["text"] != tc.expected || (response["error"] == "") != (tc.status == 200) ||
				strings.Contains(res.Body.String(), "private") {
				t.Fatal("unexpected transcript or disclosure of worker output")
			}
		})
	}
}

func TestVoiceSingleWorker(t *testing.T) {
	request := func() *http.Request { return voiceRequest("en", "application/octet-stream", 32000) }
	res := httptest.NewRecorder()
	transcribeRecording(res, request(), func(_ *exec.Cmd) ([]byte, error) {
		concurrent := httptest.NewRecorder()
		transcribeRecording(concurrent, request(), func(_ *exec.Cmd) ([]byte, error) {
			t.Fatal("started a second worker while the first was running")
			return nil, nil
		})
		if concurrent.Code != http.StatusTooManyRequests {
			t.Fatalf("concurrent recording returned %d", concurrent.Code)
		}
		return nil, context.Canceled
	})
	if res.Code != 503 || len(microphoneSlot) != 0 {
		t.Fatal("canceled worker did not release its slot")
	}
}

// Run inside the image build with the pinned model, VAD and real CLI.
// A silence-only check also passes when stdout is broken for every input.
func TestVoiceBundled(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("Linux voice bundle only")
	}
	if _, err := os.Stat("/opt/voice/whisper-cli"); errors.Is(err, os.ErrNotExist) {
		t.Skip("voice bundle is not installed")
	}
	// The pinned upstream WAV is mono 16 kHz PCM. It includes a LIST chunk,
	// so locate its data chunk instead of assuming a 44-byte header.
	wav, err := os.ReadFile("testdata/whisper-speech.wav")
	if err != nil {
		t.Fatal(err)
	}
	_, chunk, found := bytes.Cut(wav, []byte("data"))
	if !found || len(chunk) < 4 || int(binary.LittleEndian.Uint32(chunk)) != len(chunk)-4 {
		t.Fatal("invalid speech fixture")
	}
	for _, tc := range []struct {
		name, language string
		pcm            []byte
		status         int
	}{
		{"speech", "en", chunk[4:], http.StatusOK},
		{"auto language", "auto", chunk[4:], http.StatusOK},
		{"silence", "auto", make([]byte, 2*voiceRate), http.StatusUnprocessableEntity},
	} {
		t.Run(tc.name, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(t.Context(), 50*time.Second)
			defer cancel()
			r := httptest.NewRequest(http.MethodPost, "/api/transcribe?language="+tc.language, bytes.NewReader(tc.pcm)).WithContext(ctx)
			r.Header.Set("Content-Type", "application/octet-stream")
			res := httptest.NewRecorder()
			(&app{}).transcribe(res, r)
			if res.Code != tc.status {
				t.Fatalf("expected HTTP %d, got %d", tc.status, res.Code)
			}
			var result map[string]string
			if err := json.Unmarshal(res.Body.Bytes(), &result); err != nil {
				t.Fatal(err)
			}
			if tc.status == http.StatusOK {
				text := strings.ToLower(result["text"])
				if !strings.Contains(text, "americans") || !strings.Contains(text, "for your country") || len(text) > 250 {
					t.Fatal("expected the beginning and end of the speech without excessive repetition")
				}
			}
		})
	}
}
