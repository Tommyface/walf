package core

import (
	"time"
)

type huangdouDetailEntry struct {
	row       map[string]any
	expiresAt time.Time
}

type huangdouDetailCall struct {
	done chan struct{}
	row  map[string]any
	err  error
}

