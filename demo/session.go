// Package session tracks the idle time before a user must sign in again.
package session

import "time"

// Check reports the session status at now.
func Check(lastActive, now time.Time) Status {
	remaining := lastActive.Add(idleTimeout).Sub(now)
	switch {
	case remaining <= 0:
		return Expired
	case remaining <= warningWindow:
		return Expiring
	default:
		return Active
	}
}
