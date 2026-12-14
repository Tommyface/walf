package core

import (
	"sync"
	"time"
)

type legacyProtocol struct {
	InterfaceKey string `json:"interfaceKey"`
	ParamKey     string `json:"paramKey"`
	ParamIV      string `json:"paramIV"`
}

type legacySessionState struct {
	Version   int            `json:"version"`
	Scope     string         `json:"scope"`
	DeviceID  string         `json:"deviceId"`
	Token     string         `json:"token"`
	Protocol  legacyProtocol `json:"protocol"`
	UpdatedAt time.Time      `json:"updatedAt"`
}

type legacyAccess struct {
	legacyProtocol
	Token     string
	DeviceID  string
	Anonymous bool
}

type legacyAPIClient struct {
	mu      sync.Mutex
	loaded  bool
	state   legacySessionState
	access  *legacyAccess
	pending chan struct{}
	err     error
	retryAt time.Time
}











