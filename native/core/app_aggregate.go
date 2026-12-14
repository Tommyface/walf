package core

import (
	"context"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"weft/native/aggregate"
)

// 站源整合：把各站源各自的 Category 归一成统一的内容类型 contentKind。
// 原始 Category 只是站源自己的筛选参数（line:/tag:/short_play/空值都有），
// 不能当全局分组键，所以这里单独推断一层统一类型。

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
func (engine *nativeEngine) aggregateSourceItems(
	ctx context.Context,
	sources []string,
	page int,
	category, query string,
	emit *aggregateEmitter,
) (map[string][]nativeDrama, map[string]string) {
	out := make(map[string][]nativeDrama, len(sources))
	var mu sync.Mutex
	tasks := make([]aggregate.Task, 0, len(sources))
	// traceID 贯穿本轮所有源的埋点：诊断页看到一个慢源时，能顺着它找出
	// 同一轮里其它源的表现，判断是「这个源慢」还是「整轮都慢」。
	traceID := newAggregateTraceID()
	// 熔断打开的源在这里就剔除，不进 tasks：只有不进 Fanout 才真正省下
	// worker 名额与 30 秒超时预算——放进任务里再 fail-fast 仍会占住名额等调度。
	//
	// 每个被跳过的源仍然恰好推一条进度事件（source 或 failed 二选一）：
	// emit.source 与 emit.failed 都会 done.Add(1)，两个都推会让进度计数超过 total。
	skipped := make(map[string]string, 2)
	for _, raw := range sources {
		source := canonicalProviderSource(raw)
		if source == "" {
			source = strings.ToLower(strings.TrimSpace(raw))
		}
		// 已退役的内置源由同名插件接管时仍可用：只用裸 id 判断退役。
		bare := strings.ToLower(strings.TrimSpace(raw))
		if moduleSource(bare) == nil && isRetiredSource(source) {
			continue
		}
		src := source
		if sourceBreakerOpen(src) {
			// 无论有没有缓存可回填，跳过都要记：诊断页靠它区分
			// 「这个源慢」和「这个源压根没被调用」。
			recordSourceSkipped(src)
			// 熔断不等于「这个源没有内容」：它只是暂时取不到。
			// 首页/分类的第一页回填本地缓存，保证熔断期间列表不塌；
			// 搜索与翻页没有可回填的缓存（nativeCached 存的是首页目录），
			// 宁可这一路缺席，也不拿首页数据冒充搜索结果。
			//
			// 回填成功的源算「有内容」，不进失败表：它确实贡献了条目，
			// 标成失败会让 SucceededSources 与列表长度对不上。
			if page <= 1 && strings.TrimSpace(query) == "" {
				if cached := engine.nativeCached(src); len(cached.Items) > 0 {
					out[src] = append(out[src], cached.Items...)
					if emit != nil {
						emit.source(src, out[src])
					}
					continue
				}
			}
			skipped[src] = errSourceBreakerOpen.Error()
			if emit != nil {
				emit.failed(src, errSourceBreakerOpen)
			}
			continue
		}
		tasks = append(tasks, aggregate.Task{Name: src, Run: func(callCtx context.Context) error {
			input := nativeInput{Source: src, Page: page, Category: category, Query: query}
			// 计时只包住真实取数：排队等待不计入，否则排在慢源后面的
			// 健康源会显得也慢，诊断页分不清谁真的有问题。
			started := time.Now()
			observeVMPeak()
			result, err := engine.aggregateCatalogOnce(callCtx, src, input)
			recordSourceCall(src, traceID, time.Since(started), len(result.Items), err)
			// 先记熔断再分流：熔断统计要看到「没实现 search」这类非故障，
			// 由 countsAsSourceFailure 统一判断，这里不重复判断。
			sourceBreakerRecord(src, err)
			if err != nil {
				// 没实现搜索的模块在这里会报「模块未导出函数 search」。
				// 那不是故障，是它不参与搜索，不该算进「本轮未响应」。
				if query != "" && isMissingSearchError(err) {
					return nil
				}
				return err
			}
			mu.Lock()
			defer mu.Unlock()
			out[src] = append(out[src], result.Items...)
			if emit != nil {
				emit.source(src, out[src])
			}
			return nil
		}})
	}
	var onDone func(string, error)
	if emit != nil {
		onDone = func(name string, err error) {
			if err != nil {
				emit.failed(name, err)
			}
		}
	}
	failures := aggregate.FanoutObserve(ctx, tasks, aggregateWorkers(), aggregateSourceTimeout, onDone)
	failed := aggregate.FailureMap(failures)
	// 没回填出内容的熔断源进失败表：前端靠它显示「本轮未响应」，
	// 漏掉会让 SucceededSources 与实际不符（用户看到「5/5 已返回」却列表变短）。
	for name, reason := range skipped {
		failed[name] = reason
	}
	return out, failed
}

// aggregateEmitter 把单路源的取数结果转成进度事件。
//
// 事件里的 Items 是「这一路源单独成组」的结果，不是全量聚合——
// 跨源同名合并要等所有源到齐才有意义。前端按 key 去重合并即可：
// 同一 key 的 sources 取并集、episodes 取最大值、cover 取第一个非空。
type aggregateEmitter struct {
	groupID      string
	adultView    bool
	sourcesTag   bool
	contentKind  string
	total        int
	done         atomic.Int32
	mu           sync.Mutex
	finishedOnce bool
}

func newAggregateEmitter(input nativeInput, total int) *aggregateEmitter {
	return &aggregateEmitter{
		groupID:     input.GroupID,
		adultView:   input.AdultView,
		sourcesTag:  input.SourcesTagged,
		contentKind: input.ContentKind,
		total:       total,
	}
}

// items 把单源条目转成聚合卡片，并按当前内容类型筛选。
func (emit *aggregateEmitter) items(source string, items []nativeDrama) []nativeAggregateItem {
	cards := aggregateByTitleTagged(map[string][]nativeDrama{source: items}, emit.adultView, emit.sourcesTag)
	if emit.contentKind == "" {
		return cards
	}
	filtered := cards[:0]
	for _, card := range cards {
		if card.ContentKind == emit.contentKind {
			filtered = append(filtered, card)
		}
	}
	return filtered
}

func (emit *aggregateEmitter) source(source string, items []nativeDrama) {
	emitNativeEvent(nativeEvent{
		Kind: eventKindSource, GroupID: emit.groupID, Source: source, OK: true,
		Done: int(emit.done.Add(1)), Total: emit.total,
		Items: emit.items(source, items),
	})
}

func (emit *aggregateEmitter) failed(source string, err error) {
	emitNativeEvent(nativeEvent{
		Kind: eventKindSource, GroupID: emit.groupID, Source: source, OK: false,
		Error: err.Error(), Done: int(emit.done.Add(1)), Total: emit.total,
	})
}

// finish 推一条收尾事件，前端据此停掉轮询。
func (emit *aggregateEmitter) finish() {
	emit.mu.Lock()
	defer emit.mu.Unlock()
	if emit.finishedOnce {
		return
	}
	emit.finishedOnce = true
	emitNativeEvent(nativeEvent{
		Kind: eventKindDone, GroupID: emit.groupID, OK: true,
		Done: int(emit.done.Load()), Total: emit.total,
	})
}

// isMissingSearchError 判断错误是否只是「这个模块没有 search 导出」。
func isMissingSearchError(err error) bool {
	if err == nil {
		return false
	}
	message := err.Error()
	return strings.Contains(message, "模块未导出函数 search")
}

// aggregateByTitle 把同一归一化标题的多源条目合并成一条作品卡。
func aggregateByTitle(perSource map[string][]nativeDrama, adultView bool) []nativeAggregateItem {
	return aggregateByTitleTagged(perSource, adultView, false)
}

// aggregateByTitleTagged 在 sourcesTagged 时不再按模块清单判断成人源，改用调用方给的源集合。
//
// 归组本身在 native/aggregate：这里只做「按成人视图筛源 → 摊平条目 → 拿回分组 → 组装卡片」。
// 源名先排序再摊平，否则 map 迭代顺序会让同一批数据产生不同分组顺序。
func aggregateByTitleTagged(perSource map[string][]nativeDrama, adultView, sourcesTagged bool) []nativeAggregateItem {
	sources := make([]string, 0, len(perSource))
	for source := range perSource {
		sources = append(sources, source)
	}
	sort.Strings(sources)
	entries := make([]aggregate.Entry, 0, len(sources))
	located := make([]nativeDrama, 0, len(sources))
	for _, source := range sources {
		if !sourcesTagged && sourceIsAdult(source) != adultView {
			continue
		}
		for _, item := range perSource[source] {
			entries = append(entries, aggregate.Entry{Source: source, Title: item.Title})
			located = append(located, item)
		}
	}
	groups := aggregate.Cluster(entries)
	out := make([]nativeAggregateItem, 0, len(groups))
	for _, group := range groups {
		members := make([]nativeDrama, 0, len(group.Entries))
		for _, index := range group.Entries {
			members = append(members, located[index])
		}
		entry := nativeAggregateItem{
			Key: group.Key, Title: strings.TrimSpace(members[0].Title),
			ContentKind: aggregateKindByVote(members),
			Sources:     make([]nativeAggregateSource, 0, len(members)),
		}
		for _, item := range members {
			source := canonicalProviderSource(item.Source)
			src := nativeAggregateSource{
				Source: source, SourceID: item.SourceID, DramaID: item.ID,
				Title: item.Title, Cover: item.Cover, Episodes: item.Episodes,
				VIP: item.VIP, Playable: item.Episodes > 0,
				Adult: sourceIsAdult(source), Category: item.Category,
			}
			src.Score = src.Episodes
			if src.VIP != nil && *src.VIP {
				src.Score -= 1000
			}
			entry.Sources = append(entry.Sources, src)
			if entry.Cover == "" && item.Cover != "" {
				entry.Cover = item.Cover
			}
			if item.Episodes > entry.Episodes {
				entry.Episodes = item.Episodes
			}
		}
		sort.SliceStable(entry.Sources, func(i, j int) bool {
			a, b := entry.Sources[i], entry.Sources[j]
			if a.Playable != b.Playable {
				return a.Playable
			}
			return a.Score > b.Score
		})
		entry.SourceCount = len(entry.Sources)
		out = append(out, entry)
	}
	return out
}

// aggregateMode 归一化聚合取数策略。
func aggregateMode(mode string) string {
	switch strings.ToLower(strings.TrimSpace(mode)) {
	case "instant":
		return "instant"
	case "force":
		return "force"
	default:
		return "refresh"
	}
}

func (engine *nativeEngine) nativeAggregateCatalog(ctx context.Context, input nativeInput) (result nativeAggregateResult, err error) {
	// 整轮端到端耗时（含排队与合并），与单源取数耗时分开统计：
	// 两者差得多说明瓶颈在调度或合并，而不是源本身。
	roundStarted := time.Now()
	defer func() { recordAggregateRound(time.Since(roundStarted)) }()
	// instant：只读缓存，绝不联网。首屏用它拿到零延迟的第一帧。
	if aggregateMode(input.Mode) == "instant" {
		cached := engine.nativeAggregateCached(input)
		cached.Cached = true
		return cached, nil
	}
	// 完整聚合结果短期复用：切类型/切视图来回翻时不再每轮重新联网。
	// refine 是后台补拉，必须绕过缓存；分页只缓存当前页。
	if !input.Refine && strings.TrimSpace(input.Query) == "" {
		key := aggregateCacheKey(input)
		if hit, ok := aggregateResultCached(key); ok {
			recordCacheLookup(true)
			hit.Cached = true
			return hit, nil
		}
		recordCacheLookup(false)
		defer func() {
			if err == nil {
				aggregateResultRemember(key, result)
			}
		}()
	}
	// stale-while-revalidate：第一页、无搜索、非补拉时，先用本地分源快照回一屏，
	// 刷新交给后台。用户打开应用不该等网络，看到旧一版数据也比看转圈强。
	if !input.Refine && input.Page <= 1 && strings.TrimSpace(input.Query) == "" &&
		aggregateMode(input.Mode) == "refresh" {
		stale := engine.nativeAggregateCached(input)
		if len(stale.Items) > 0 {
			engine.scheduleAggregateRefresh(input)
			stale.Cached = true
			stale.Stale = true
			// 不再向用户展示「正在后台更新」提示：刷新失败时该提示会与画面
			// 长期不符（用户反馈"提示在更新但实际没有"）。后台刷新照常调度。
			return stale, nil
		}
	}
	sources := input.Sources
	if len(sources) == 0 {
		sources = aggregateSourceIDs()
	}
	// 首屏只等优先级高的前几路源，返回 partial=true；其余源后台继续取。
	// 调用方拿到 partial 后可用同一 groupId 再发一次请求合并完整结果。
	partial := len(sources) > aggregatePriorityCount && input.Page <= 1 &&
		strings.TrimSpace(input.Query) == "" && !input.Refine
	if partial {
		first := append([]string{}, sources[:aggregatePriorityCount]...)
		perSource, failed := engine.aggregateSourceItems(ctx, first, 1, strings.TrimSpace(input.Category), "", nil)
		items := aggregateByTitleTagged(perSource, input.AdultView, input.SourcesTagged)
		if input.ContentKind != "" {
			filtered := items[:0]
			for _, item := range items {
				if item.ContentKind == input.ContentKind {
					filtered = append(filtered, item)
				}
			}
			items = filtered
		}
		result = nativeAggregateResult{
			Items: items, Page: 1, TotalSources: len(sources), FailedSources: failed,
			HasMore: true, Partial: true, GroupID: input.GroupID,
			SucceededSources: len(first) - len(failed),
		}
		if result.Items == nil {
			result.Items = []nativeAggregateItem{}
		}
		return result, nil
	}
	// 全量一轮要等所有源，这里是「几分钟没有反馈」的重灾区：
	// 每路源回来都推一条事件，前端边到边铺卡。
	emit := newAggregateEmitter(input, len(sources))
	defer emit.finish()
	perSource, failed := engine.aggregateSourceItems(ctx, sources, max(1, input.Page), strings.TrimSpace(input.Category), strings.TrimSpace(input.Query), emit)
	items := aggregateByTitleTagged(perSource, input.AdultView, input.SourcesTagged)
	if input.ContentKind != "" {
		filtered := items[:0]
		for _, item := range items {
			if item.ContentKind == input.ContentKind {
				filtered = append(filtered, item)
			}
		}
		items = filtered
	}
	sourceSet := map[string]bool{}
	for _, raw := range sources {
		source := canonicalProviderSource(raw)
		if source == "" {
			source = strings.ToLower(strings.TrimSpace(raw))
		}
		sourceSet[source] = true
	}
	result = nativeAggregateResult{
		Items: items, Page: max(1, input.Page), TotalSources: len(sourceSet), FailedSources: failed,
		HasMore:          len(items) >= 30,
		SucceededSources: len(sources) - len(failed),
	}
	if result.Items == nil {
		result.Items = []nativeAggregateItem{}
	}
	return result, nil
}

func (engine *nativeEngine) nativeAggregateSources(ctx context.Context, input nativeInput) (nativeAggregateResult, error) {
	emit := newAggregateEmitter(input, len(input.Sources))
	defer emit.finish()
	perSource, failed := engine.aggregateSourceItems(ctx, input.Sources, 1, "", input.Query, emit)
	items := aggregateByTitleTagged(perSource, input.AdultView, input.SourcesTagged)
	key := normalizeAggregateTitle(input.Query)
	if input.AggregateKey != "" {
		key = input.AggregateKey
	}
	matched := []nativeAggregateItem{}
	for _, item := range items {
		if item.Key == key || strings.EqualFold(item.Title, input.Query) {
			matched = append(matched, item)
		}
	}
	return nativeAggregateResult{
		Items: matched, FailedSources: failed, TotalSources: len(perSource),
		SucceededSources: len(perSource) - len(failed),
	}, nil
}

// nativeAggregateCached 用各源已有目录缓存拼聚合页，不发起任何网络请求。
// 首帧靠它秒出，随后再走 aggregateCatalog 拿新数据。
func (engine *nativeEngine) nativeAggregateCached(input nativeInput) nativeAggregateResult {
	sources := input.Sources
	if len(sources) == 0 {
		sources = aggregateSourceIDs()
	}
	perSource := make(map[string][]nativeDrama, len(sources))
	for _, raw := range sources {
		source := canonicalProviderSource(raw)
		if source == "" {
			source = strings.ToLower(strings.TrimSpace(raw))
		}
		if items := engine.nativeCached(source).Items; len(items) > 0 {
			perSource[source] = items
		}
	}
	items := aggregateByTitleTagged(perSource, input.AdultView, input.SourcesTagged)
	if input.ContentKind != "" {
		filtered := items[:0]
		for _, item := range items {
			if item.ContentKind == input.ContentKind {
				filtered = append(filtered, item)
			}
		}
		items = filtered
	}
	result := nativeAggregateResult{
		Items: items, Page: 1, TotalSources: len(sources),
		HasMore: len(items) >= 30, Cached: true,
		SucceededSources: len(perSource),
	}
	if result.Items == nil {
		result.Items = []nativeAggregateItem{}
	}
	return result
}

// aggregateRefreshHook 让测试替换后台刷新动作。
// 生产路径下为 nil，scheduleAggregateRefresh 会真的起一个 goroutine。
var aggregateRefreshHook func(engine *nativeEngine, input nativeInput)

// scheduleAggregateRefresh 在返回本地快照之后，后台拉一轮新数据。
//
// 强制 force + Refine：两个标记都会绕开结果缓存与快照短路，否则后台任务
// 会立刻又命中同一份快照，永远刷不到新数据。
func (engine *nativeEngine) scheduleAggregateRefresh(input nativeInput) {
	if aggregateRefreshHook != nil {
		aggregateRefreshHook(engine, input)
		return
	}
	refresh := input
	refresh.Mode = "force"
	refresh.Refine = true
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), aggregateRefreshTimeout)
		defer cancel()
		_, _ = engine.nativeAggregateCatalog(ctx, refresh)
	}()
}

// aggregateRefreshTimeout 是后台刷新一轮的上限：比单源 30 秒宽，但不会无限挂着。
const aggregateRefreshTimeout = 90 * time.Second
