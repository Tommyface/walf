package core

import (
	"context"
	"strings"
	"time"
)

type nativeAggregateSource struct {
	Source   string `json:"source"`
	SourceID string `json:"sourceId"`
	DramaID  string `json:"dramaId"`
	Title    string `json:"title"`
	Cover    string `json:"cover"`
	Episodes int    `json:"episodes"`
	VIP      *bool  `json:"vip,omitempty"`
	Playable bool   `json:"playable"`
	Score    int    `json:"score"`
	Adult    bool   `json:"adult"`
	Category string `json:"category,omitempty"`
}

type nativeAggregateItem struct {
	Key         string                  `json:"key"`
	TitleKeys   []string                `json:"titleKeys"`
	Title       string                  `json:"title"`
	Cover       string                  `json:"cover"`
	ContentKind string                  `json:"contentKind"`
	Episodes    int                     `json:"episodes"`
	SourceCount int                     `json:"sourceCount"`
	Sources     []nativeAggregateSource `json:"sources"`
}

type nativeAggregateResult struct {
	Items         []nativeAggregateItem `json:"items"`
	HasMore       bool                  `json:"hasMore"`
	Page          int                   `json:"page"`
	TotalSources  int                   `json:"totalSources"`
	FailedSources map[string]string     `json:"failedSources,omitempty"`
	Partial       bool                  `json:"partial,omitempty"`
	Cached        bool                  `json:"cached,omitempty"`
	// Stale 表示这批数据来自本地快照，后台正在刷新。
	// 前端据此显示「正在更新」，而不是当成最新结果。
	Stale bool `json:"stale,omitempty"`
	// Warning 是给前端展示的一行提示（如「已显示本地快照，正在后台更新」）。
	Warning string `json:"warning,omitempty"`
	GroupID string `json:"groupId,omitempty"`
	// SucceededSources 是「这次真的返回了内容」的源数量。
	// 前端用它拼「4/5 个源已返回」——只说失败数不够：没失败但也可能是空目录，
	// 用户看到「5/5 已返回」却发现列表短，会以为是应用吞了结果。
	SucceededSources int `json:"succeededSources"`
}

const (
	kindShortDrama = "short_drama"
	kindLiveAction = "live_action"
	kindVideo      = "video"
	kindAIDuanju   = "ai_duanju"
	kindAIManhua   = "ai_manhua"
	kindAIMogai    = "ai_mogai"
	kindAIHuanlian = "ai_huanlian"
)

// normalizeAggregateTitle 生成聚合键：去噪后缀、去标点空白、全角转半角、小写。
// normalizeAggregateTitle 生成聚合键：三段式（剥噪 → 繁简/数字归一 → 字符过滤）。
// 实现位于 aggregate_title.go，与 titlesMatch 共用同一套规则。
func normalizeAggregateTitle(title string) string {
	return aggregateTitleKey(title)
}

// inferContentKind 按优先级推断统一内容类型。
// 顺序固定：漫剧 > 魔改 > 换脸 > AI 短剧 > 视频 > 真人 > 普通短剧。
func inferContentKind(drama nativeDrama) string {
	haystack := strings.ToLower(strings.Join([]string{
		drama.Category, drama.Title, strings.Join(drama.Tags, " "),
	}, " "))
	has := func(needles ...string) bool {
		for _, needle := range needles {
			if strings.Contains(haystack, needle) {
				return true
			}
		}
		return false
	}
	switch {
	case has("ai-manju", "漫剧", "动态漫", "漫画", "manju"):
		return kindAIManhua
	case has("ai-mogai", "魔改", "mogai"):
		return kindAIMogai
	case has("ai-huanlian", "换脸", "huanlian"):
		return kindAIHuanlian
	case has("ai-duanju", "aishop", "ai短剧", "ai剧", "aiduanju"):
		return kindAIDuanju
	case has("vlog", "花絮", "预告", "幕后", "视频", "clip", "trailer", "video"):
		return kindVideo
	case has("真人", "都市", "甜宠", "逆袭", "古装", "悬疑", "短剧", "duanju"):
		return kindLiveAction
	default:
		return kindShortDrama
	}
}

var contentKindPriority = map[string]int{
	kindAIManhua: 7, kindAIMogai: 6, kindAIHuanlian: 5,
	kindAIDuanju: 4, kindVideo: 3, kindLiveAction: 2, kindShortDrama: 1,
}

func aggregateKindByVote(items []nativeDrama) string {
	counts := map[string]int{}
	for _, item := range items {
		kind := inferContentKind(item)
		counts[kind]++
	}
	best, bestCount := kindShortDrama, -1
	for kind, count := range counts {
		if count > bestCount || (count == bestCount && contentKindPriority[kind] > contentKindPriority[best]) {
			best, bestCount = kind, count
		}
	}
	return best
}

func sourceIsAdult(source string) bool {
	manifest := moduleManifestByID(source)
	if manifest == nil {
		return false
	}
	return manifest.Adult != nil && *manifest.Adult
}

func moduleManifestByID(id string) *moduleManifest {
	for _, manifest := range ModuleManifests() {
		if manifest.ID == canonicalProviderSource(id) {
			copy := manifest
			return &copy
		}
	}
	return nil
}

// aggregatePriorityCount 是首屏优先拉取的站源数量。
// 首屏只等这批源即可出卡片，剩余源在后台继续补，避免被慢源拖住。
const aggregatePriorityCount = 4

// 聚合取数的并发与超时。
//
// 并发原先写死 6。50 个源时这意味着后 44 个源要排 8 轮，一轮 12 秒就是
// 100 秒起步；更糟的是它与「同时还在跑的详情/预热/换源」互不通气——
// 预算紧张时照样硬开 6 路。现在并发按全局 goja 预算算（见 aggregateWorkers），
// 预算宽裕时放到 10 路吃满带宽，紧张时自动收窄。
//
// 单源 30 秒保证一个卡死的源最多让整页等一轮。
const (
	aggregateSourceWorkersMax = 10
	aggregateSourceWorkersMin = 2
	aggregateSourceTimeout    = 30 * time.Second
)

// aggregateWorkers 按当前存活的 goja 实例数算本轮聚合并发上限。
//
// 每路源在取数期间会占住一个模块实例（模块单实例上限 8、每个实例驻留一份
// 模块代码），所以并发路数直接决定内存峰值。留一半预算给用户正在等的那条
// 链路（详情/解析/预热），剩下的给后台聚合。
func aggregateWorkers() int {
	spare := moduleGlobalVMBudget - moduleLiveVMs.Load()
	workers := int(spare / 2)
	if workers > aggregateSourceWorkersMax {
		workers = aggregateSourceWorkersMax
	}
	if workers < aggregateSourceWorkersMin {
		workers = aggregateSourceWorkersMin
	}
	return workers
}

// aggregateSourceIDs 返回聚合要跑的源集合：注册表里有目录能力的源优先，
// 再并上调用方给的固定顺序。源清单不再从模块清单或内置分发表推导。
func aggregateSourceIDs() []string {
	seen := map[string]bool{}
	out := make([]string, 0, len(crossSourceOrder)+sourceAdapters.Len())
	add := func(id string) {
		normalized := canonicalProviderSource(id)
		if normalized == "" {
			normalized = strings.ToLower(strings.TrimSpace(id))
		}
		if normalized == "" || seen[normalized] {
			return
		}
		seen[normalized] = true
		out = append(out, normalized)
	}
	for _, id := range crossSourceOrder {
		add(id)
	}
	for _, item := range sourceAdapters.List() {
		if item.Meta().AllowEmptyCatalog {
			continue
		}
		add(item.ID())
	}
	return out
}

// aggregateCatalogOnce 走适配层策略执行单源目录：超时、重试、限速、健康统计。
func (engine *nativeEngine) aggregateCatalogOnce(ctx context.Context, src string, input nativeInput) (nativeCatalogResult, error) {
	var result nativeCatalogResult
	runner := sourceAdapters.Runner(src)
	err := runner.Run(ctx, "catalog", func(callCtx context.Context) error {
		value, callErr := engine.nativeCatalog(callCtx, input)
		if callErr != nil {
			return classifyAggregateError(callErr)
		}
		result = value
		return nil
	})
	return result, err
}

// aggregateSourceItems 并发拉取每个源的目录页；单源失败不影响整体。
// 并发上限、单源超时与失败归因都在 native/aggregate 的 Fanout 里，这里只提供取数闭包。
//
// emit 非空时每路源结束都推一条进度事件：前端据此边到边铺卡，
// 而不是等 50 个源全部跑完才看到第一张图。emit 为 nil 时行为与旧版一致。
