package core

import (
	"sync"
	"time"
)

const rankingCacheTTL = 5 * time.Minute

type rankingBoard struct {
	ID          string `json:"id"`
	Source      string `json:"source"`
	Name        string `json:"name"`
	Description string `json:"description"`
	path        string
	upstreamKey string
}

var rankingBoards = []rankingBoard{}

type rankingItem struct {
	Rank   int    `json:"rank"`
	Drama  Drama  `json:"drama"`
	Metric string `json:"metric,omitempty"`
}

type rankingPage struct {
	BoardID     string        `json:"boardId"`
	Page        int           `json:"page"`
	Items       []rankingItem `json:"items"`
	HasMore     bool          `json:"hasMore"`
	TotalPages  int           `json:"totalPages,omitempty"`
	UpdatedText string        `json:"updatedText,omitempty"`
	FetchedAt   time.Time     `json:"fetchedAt"`
	Stale       bool          `json:"stale,omitempty"`
	Warning     string        `json:"warning,omitempty"`
}

type rankingCall struct {
	done chan struct{}
	page rankingPage
	err  error
}

type rankingCache struct {
	mu      sync.Mutex
	pages   map[string]rankingPage
	pending map[string]*rankingCall
}




// nativeRankingBoardSupported 判断该榜单的站源在当前构建里有没有真实抓取实现。
// 没有实现的榜单项不能在 UI 里出现，否则点了只会报错。
//
// S7 之后内置榜单源（hongguo/huangdou/huangju）的 Go 实现已全部移除，
// 只有同名模块接管时才算有实现；模块自带榜单分类的板子由
// appendModuleRankingBoards 另行生成。




// fetchModuleRankingPage 用模块的目录能力实现榜单：模块分类里带「榜」的
// 分类会被登记为榜单板，这里按分类名取目录第一页作为榜单内容。

// cachedModuleRankingBoards 只用已缓存的分类登记模块榜单板。
//
// 榜单板列表在首屏就要返回，绝不能在这里跑模块 JS：慢源单次分类要几十秒，
// 会拖住启动；更要命的是超时打断 goja 后实例必须重建，混进启动路径就会
// 让整个应用起不来。分类缓存 categoryOptions 已经随剧库落盘并在冷启动
// 恢复，这里直接读它即可，用户浏览过某站源后它的榜单板就自动出现。

// moduleRankingBoardSource 从模块榜单板 ID（<source>-<category>）解析出站源。

