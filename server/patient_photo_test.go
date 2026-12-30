package main

import (
	"bytes"
	"encoding/base64"
	"image"
	"image/jpeg"
	"net/http/httptest"
	"strings"
	"testing"
)

func samplePhoto(t *testing.T, width, height int) []byte {
	t.Helper()
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, image.NewRGBA(image.Rect(0, 0, width, height)), nil); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func TestNormalizePatientPhoto(t *testing.T) {
	input := samplePhoto(t, photoEdge, 300)
	metadata := []byte("private marker")
	// Insert a JPEG comment following the start marker. Append additional data, too.
	var src bytes.Buffer
	src.Write(input[:2])
	src.Write([]byte{0xff, 0xfe, 0, byte(len(metadata) + 2)})
	src.Write(metadata)
	src.Write(input[2:])
	src.Write(metadata)
	data, err := normalizePatientPhoto(photoPrefix + base64.StdEncoding.EncodeToString(src.Bytes()))
	if err != nil {
		t.Fatal(err)
	}
	cfg, err := jpeg.DecodeConfig(bytes.NewReader(data))
	if err != nil || cfg.Width != photoEdge || cfg.Height != 300 || bytes.Contains(data, metadata) {
		t.Fatal("photo dimensions changed or metadata retained")
	}
}

func TestInvalidPatientPhotos(t *testing.T) {
	valid := samplePhoto(t, 64, 64)
	encode := base64.StdEncoding.EncodeToString
	for name, input := range map[string]string{
		"external":   "https://example.test/photo.jpg",
		"wrong type": "data:image/png;base64," + encode(valid),
		"malformed":  photoPrefix + "!!",
		"not image":  photoPrefix + encode([]byte("invalid")),
		"truncated":  photoPrefix + encode(valid[:len(valid)-15]),
		"too wide":   photoPrefix + encode(samplePhoto(t, photoEdge+1, 10)),
		"too tall":   photoPrefix + encode(samplePhoto(t, 10, photoEdge+1)),
		"oversize":   photoPrefix + encode(append(valid, make([]byte, photoLimit+1-len(valid))...)),
	} {
		if _, err := normalizePatientPhoto(input); err == nil {
			t.Errorf("accepted %s photo", name)
		}
	}
}

func TestPatientPhotoRequestLimit(t *testing.T) {
	body := `{"photo":"` + strings.Repeat("A", 72000) + `"}`
	var in struct{ Photo *string }
	if readJSON(httptest.NewRecorder(), httptest.NewRequest("POST", "/", strings.NewReader(body)), &in) {
		t.Fatal("standard endpoint body limit was raised")
	}
	if !readJSONLimit(httptest.NewRecorder(), httptest.NewRequest("POST", "/", strings.NewReader(body)), &in, 1<<20) {
		t.Fatal("patient photo could not be read")
	}
	w := httptest.NewRecorder()
	(&app{}).patients(w, httptest.NewRequest("POST", "/api/patients", strings.NewReader(
		`{"name":"Patient","phone":"9000000000","dob":"1991-01-01","gender":"Other","photo":"invalid"}`)))
	if w.Code != 400 || !strings.Contains(w.Body.String(), "photo") {
		t.Fatalf("bad photo was not rejected, received %d %s", w.Code, w.Body)
	}
}
