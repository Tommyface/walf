package core

import (
	"context"
	"strings"
	"time"
)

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
