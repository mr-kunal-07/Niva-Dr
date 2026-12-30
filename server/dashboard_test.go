package main

import (
	"slices"
	"testing"
	"time"
)

func TestDoctorWithinHours(t *testing.T) {
	h := defaultBookingHours()
	day, _ := calendarDay("2028-02-29")
	d := &h.Days[day.Weekday()]
	d.DoctorStart = "10:15"
	d.DoctorEnd = "10:45"
	if h.validate() != nil || !slices.Equal(h.available(day, day, nil), []string{"10:15", "10:30"}) {
		t.Fatal("slots outside doctor hours")
	}
	d.DoctorStart = "08:45"
	if h.validate() == nil {
		t.Fatal("outside clinic")
	}
	d.DoctorStart = "10:36"
	if h.validate() == nil {
		t.Fatal("short consultation")
	}
}
func TestCustomWindow(t *testing.T) {
	now := time.Date(2024, 12, 31, 18, 30, 0, 0, time.UTC)
	for _, v := range []struct {
		from, to string
		n        int
	}{
		{"2024-01-01", "2024-12-31", 366}, {"2024-01-01", "2025-01-01", 0}, {"2025-01-01", "2025-01-01", 1}, {"2024-02-30", "2024-04-02", 0}, {"2024-05-01", "2024-04-30", 0}, {"2025-01-01", "2025-01-02", 0}} {
		_, _, days := dashboardRange("custom", v.from, v.to, now)
		if len(days) != v.n {
			t.Fatal(v)
		}
	}
	s, e, d := dashboardRange("yesterday", "", "", now)
	if s.Format(time.DateOnly) != "2024-12-31" || e.Format(time.DateOnly) != "2025-01-01" || len(d) != 1 {
		t.Fatal("Indian midnight")
	}
}
