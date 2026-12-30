package main

import (
	"net/http"
	"os"
	"time"
)

// Open only the signed release on each request, so a new build is available
// without copying the Flutter workspace into the public web directory.
func androidInstaller(path string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		file, err := os.Open(path)
		if err != nil {
			problem(w, http.StatusNotFound, "Android installer is unavailable.")
			return
		}
		defer file.Close()
		info, err := file.Stat()
		if err != nil || !info.Mode().IsRegular() || info.Size() == 0 {
			problem(w, http.StatusServiceUnavailable, "Android installer is unavailable.")
			return
		}
		// A full APK can take longer than the normal API write timeout on mobile.
		_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(15 * time.Minute))
		w.Header().Set("Content-Type", "application/vnd.android.package-archive")
		w.Header().Set("Content-Disposition", `attachment; filename="Niva-Clinic.apk"`)
		w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
		http.ServeContent(w, r, "Niva-Clinic.apk", info.ModTime(), file)
	}
}
