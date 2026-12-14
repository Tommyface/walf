package core

import (
	"regexp"
	"sync"
	"time"
)

const (
	dsdBaseURL   = "https://www.dsd.com.se"
	dsdUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)

var dsdBackgroundURL = regexp.MustCompile(`(?i)url\(\s*["']?([^"')]+)`)

type dsdPageLimit struct {
	pages     int
	updatedAt time.Time
}

type dsdCatalogState struct {
	mu         sync.Mutex
	categories []nativeCategory
	updatedAt  time.Time
	limits     map[string]dsdPageLimit
}









