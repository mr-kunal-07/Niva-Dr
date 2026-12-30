package main

import (
	"bytes"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"mime/multipart"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestNormalizeLogo(t *testing.T) {
	for _, img := range [][]byte{nil, []byte("<svg/>"), []byte("not a photo"), make([]byte, logoLimit+1)} {
		if _, err := normalizeLogo(img); err == nil {
			t.Fatal("accepted invalid image")
		}
	}
	var data bytes.Buffer
	src := image.NewNRGBA(image.Rect(0, 0, 800, 400))
	src.Set(0, 0, color.NRGBA{R: 240, A: 168})
	if err := jpeg.Encode(&data, src, nil); err != nil {
		t.Fatal(err)
	}
	data.WriteString("trailing-metadata")
	result, err := normalizeLogo(data.Bytes())
	if err != nil {
		t.Fatal(err)
	}
	cfg, err := png.DecodeConfig(bytes.NewReader(result))
	if err != nil || cfg.Width != 384 || cfg.Height != 192 || bytes.Contains(result, []byte("trailing-metadata")) {
		t.Fatal("logo not normalized correctly")
	}
	data.Reset()
	if err := png.Encode(&data, image.NewGray(image.Rect(0, 0, 4097, 2))); err != nil {
		t.Fatal(err)
	}
	if _, err := normalizeLogo(data.Bytes()); err == nil {
		t.Fatal("oversize dimensions accepted")
	}
}
func TestProfileUpdateValidation(t *testing.T) {
	for _, tc := range []struct {
		name, version string
		remove, valid bool
	}{
		{"  Sample Care  ", "1", true, true}, {"क्लिनिक", "0", false, true}, {"", "1", false, true},
		{"Two\nlines", "3", false, false}, {strings.Repeat("x", 101), "1", false, false}, {"abc", "-1", false, false},
	} {
		var b bytes.Buffer
		writer := multipart.NewWriter(&b)
		writer.WriteField("clinicName", tc.name)
		writer.WriteField("version", tc.version)
		if tc.remove {
			writer.WriteField("removeLogo", "true")
		}
		writer.Close()
		req := httptest.NewRequest("PUT", "/api/profile", &b)
		req.Header.Set("Content-Type", writer.FormDataContentType())
		in, err := readProfileChange(httptest.NewRecorder(), req)
		if (err == nil) != tc.valid {
			t.Errorf("unexpected validation for %q: %v", tc.name, err)
		}
		if err == nil && (in.changeLogo != tc.remove || in.name != strings.TrimSpace(tc.name)) {
			t.Error("unexpected profile change")
		}
	}
}
