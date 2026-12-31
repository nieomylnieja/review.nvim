package session

import (
	"testing"
	"time"
)

func TestCheck(t *testing.T) {
	lastActive := time.Date(2026, time.January, 1, 12, 0, 0, 0, time.UTC)
	for _, tt := range []struct {
		name string
		idle time.Duration
		want Status
	}{
		{"before warning", 14*time.Minute - time.Second, Active},
		{"warning starts", 14 * time.Minute, Expiring},
		{"expiry", 15 * time.Minute, Expired},
		{"past expiry", 16 * time.Minute, Expired},
	} {
		t.Run(tt.name, func(t *testing.T) {
			got := Check(lastActive, lastActive.Add(tt.idle))
			if got != tt.want {
				t.Errorf("Check after %v = %q, want %q", tt.idle, got, tt.want)
			}
		})
	}
}
