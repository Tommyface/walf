package core

import (
	"context"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"weft/native/aggregate"
)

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
			// 把本轮 groupId 挂到 ctx：模块的 host.reportProgress 要带着它
			// 上报，前端才能只认自己这一轮。挂 ctx 而不是全局变量，同进程
			// 并发两轮聚合时不会互相串台。
			if emit != nil {
				callCtx = withAggregateGroup(callCtx, emit.groupID)
			}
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
