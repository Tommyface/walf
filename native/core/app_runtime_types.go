package core

import (
	"context"
	"encoding/json"
	"net/http"
	"sync"
	"time"
)

type Config struct {
	dataDir             string
	MaxPagesPerSort     int
	PageSize            int
	Retries             int
	InsecureTLS         bool
	HuangguoAIURL       string
	HuangguoWorkerURL   string
	HuangdouPlatformKey string
	HuangguoVideoURL    string
	HuangdouURL         string
	HongguoURL          string
	HuangjuURL          string
	HuangjuAPIURL       string
	YeguoURL            string
	YeguoAPIURL         string
	DSDURL              string
	SoraniURL           string
	SoraniAPIURL        string
	GuipianURL          string
	HanxiaoquanURL      string
	ChengguoURL         string
	ChengguoAPIURL      string
	Token               string
	AESKeyHex           string
	InterfaceKey        string
	ParamKey            string
	ParamIV             string
	APIBase             string
	CDNURL              string
}

type Downloader struct {
	rankings              rankingCache
	cfg                   Config
	client                *http.Client
	huangdouDetails       map[string]huangdouDetailEntry
	huangdouDetailPending map[string]*huangdouDetailCall
	providerMu            sync.Mutex
	providerHosts         map[string]string
	limiter               *requestLimiter
	proxyRouter           *proxyRouter
	hongguoOnce           sync.Once
	hongguo               *hongguoAppClient
	yeguoOnce             sync.Once
	yeguo                 *yeguoAPIClient
	dsdCatalog            dsdCatalogState
	diagnostics           *diagnosticLog
	apiMu                 sync.Mutex
	apiBase               string
	apiFailures           map[string]time.Time
	legacyOnce            sync.Once
	legacy                *legacyAPIClient
	previewMu             sync.Mutex
	previewSessions       map[string]*huangguoPreviewSession
	customSources         *customRegistry
}

func defaultConfig() Config { return Config{MaxPagesPerSort: 50, PageSize: 30, Retries: 2} }

type nativeDrama struct {
	MetadataSchema int      `json:"metadataSchema"`
	ID             string   `json:"id"`
	Source         string   `json:"source"`
	SourceID       string   `json:"sourceId"`
	Title          string   `json:"title"`
	Description    string   `json:"description"`
	Cover          string   `json:"cover"`
	Episodes       int      `json:"episodes"`
	Category       string   `json:"category"`
	VIP            *bool    `json:"vip"`
	Heat           string   `json:"heat,omitempty"`
	Views          string   `json:"views,omitempty"`
	OnlineDate     string   `json:"onlineDate,omitempty"`
	Tags           []string `json:"tags,omitempty"`
	ReleaseStatus  string   `json:"releaseStatus,omitempty"`
}

type nativeInput struct {
	LAN              json.RawMessage         `json:"lan"`
	ExpectedVersions map[string]string       `json:"expectedVersions"`
	SystemProxy      nativeSystemProxy       `json:"systemProxy"`
	Settings         nativeResourceSettings  `json:"settings"`
	JobIDs           []string                `json:"jobIds"`
	PlaybackSession  string                  `json:"playbackSession"`
	StartMS          int64                   `json:"startMs"`
	DurationMS       int64                   `json:"durationMs"`
	Board            string                  `json:"board"`
	Entries          []nativeDownloadEpisode `json:"entries"`
	JobID            string                  `json:"jobId"`
	Command          string                  `json:"command"`
	Action           string                  `json:"action"`
	Directory        string                  `json:"directory"`
	Source           string                  `json:"source"`
	Page             int                     `json:"page"`
	Query            string                  `json:"query"`
	Category         string                  `json:"category"`
	Drama            nativeDrama             `json:"drama"`
	Chapter          Chapter                 `json:"chapter"`
	Index            int                     `json:"index"`
	Quality          int                     `json:"quality"`
	Session          string                  `json:"session"`
	Sequence         int64                   `json:"sequence"`
	Force            bool                    `json:"force"`
	CustomSources    json.RawMessage         `json:"customSources"`
	ModulePath       string                  `json:"modulePath"`
	RegistryURL      string                  `json:"registryUrl"`
	IncludeAdult     bool                    `json:"includeAdult"`
	Sources          []string                `json:"sources"`
	AdultView        bool                    `json:"adultView"`
	ContentKind      string                  `json:"contentKind"`
	AggregateKey     string                  `json:"aggregateKey"`
	GroupID          string                  `json:"groupId"`
	Refine           bool                    `json:"refine"`
	// Mode 决定聚合的取数策略：
	//   instant  只读内存/磁盘缓存，绝不联网（首屏用）
	//   refresh  缓存优先，缺失或过期时才联网
	//   force    强制联网（用户明确要求）
	// 空值等价于 refresh，保持旧调用的行为。
	Mode string `json:"mode"`
	// Stage 是门面动作内部的子阶段，用于把多个旧 action 收进一个入口：
	//   stream: resolve | fallback
	//   aggregate: page | sources
	Stage         string `json:"stage"`
	SourcesTagged bool   `json:"sourcesTagged"`
	CachedOnly    bool   `json:"cachedOnly"`
	// EarlyReturn 让换源在「找到第一个完整候选」时就返回，
	// 其余候选在后台继续补并通过事件通道推送。
	EarlyReturn bool `json:"earlyReturn"`
	// Select 承载 F3 工具链的声明式解析请求 {html, selector, primitive, arg}。
	// 用 RawMessage 而不是拆字段，避免把一次性的工具入参污染主 action 结构。
	Select json.RawMessage `json:"select"`
	// UpdateCandidate 承载云更新 apply 阶段回传的候选 {id,version,mainSha256,signature}。
	// 用 RawMessage 是为了与 check 阶段的返回结构一一对应，避免重复拆字段。
	UpdateCandidate json.RawMessage `json:"updateCandidate"`
}

type nativeCatalogResult struct {
	Items       []nativeDrama `json:"items"`
	HasMore     bool          `json:"hasMore"`
	Page        int           `json:"page"`
	Warning     string        `json:"warning,omitempty"`
	LocalSearch bool          `json:"localSearch"`
	Fresh       bool          `json:"fresh"`
	hongguo     *hongguoCatalogState
	saveError   error
}

type nativePlan struct {
	ExpiresAt       int64             `json:"expiresAt,omitempty"`
	PrefetchedBytes int64             `json:"prefetchedBytes,omitempty"`
	DanmakuID       string            `json:"danmakuId,omitempty"`
	Local           bool              `json:"local"`
	URL             string            `json:"url"`
	Headers         map[string]string `json:"headers"`
	Key             string            `json:"decryptionKey,omitempty"`
	Quality         int               `json:"quality"`
	Qualities       []int             `json:"qualities"`
	Session         string            `json:"session,omitempty"`
	RouteIndex      int               `json:"routeIndex"`
	RouteCount      int               `json:"routeCount"`
}

type nativeEngine struct {
	lanMu            sync.Mutex
	lan              *nativeLANServer
	settingsMu       sync.Mutex
	settings         nativeResourceSettings
	readMu           sync.Mutex
	reads            map[string]nativeReadRequest
	readCount        int
	work             map[string]bool
	downloads        *nativeDownloads
	downloader       *Downloader
	directory        string
	mu               sync.Mutex
	catalogs         map[string][]nativeDrama
	catalogStates    map[string]nativeCatalogState
	sourceProbes     map[string]nativeSourceProbe
	coverBackfill    map[string]time.Time
	categoryOptions  map[string][]nativeCategory
	hongguoCatalog   *hongguoCatalogState
	recommendations  map[string]nativeRecommendationState
	catalogSaveError error
	// catalogSaveTimer 是剧库写盘的防抖定时器：一轮刷新里每个站源抓完
	// 都会碰一次剧库，原来每次都全量 Marshal + 写盘 + fsync，七个源就是
	// 七次重 IO，而且都在锁内，把首页的其它 IPC 一起堵住。
	catalogSaveTimer *time.Timer
	sourceSaveError  error
	covers           *nativeCoverCache
	stream           *nativeStreamServer
	playbacks        map[string]nativePlaybackChoice
	playbackMu       sync.Mutex
	playbackSequence int64
	playbackCancel   context.CancelFunc
	sourceTasks      map[string]*nativeSourceTask
	sourceRecords    map[string]nativeSourceRecord
	sourceCatalogMu  sync.Mutex
	sourceCatalogs   map[string]chan struct{}
}

var nativeState struct {
	sync.Mutex
	engine *nativeEngine
}
