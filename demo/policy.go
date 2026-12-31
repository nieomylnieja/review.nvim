package session

import "time"

const (
	idleTimeout   = 15 * time.Minute
	warningWindow = time.Minute
)

// Status indicates whether the user needs to renew a session.
type Status string

// A session enters the warning window one minute before it expires.
const (
	Active   Status = "active"
	Expiring Status = "expiring"
	Expired  Status = "expired"
)
