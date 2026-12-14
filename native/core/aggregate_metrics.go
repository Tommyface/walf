package core

import (
	"sync"
	"sync/atomic"
	"time"
)

// 聚合埋点：让诊断页能回答「哪个源慢、哪个源失败率高、缓存命中率多少」。
//
// 为什么需要它：
// 零内置源之后，源失效没有任何编译期信号——宿主的站点知识已全部下沉到模块，
// 哪个模块该下架只能靠运行数据判断。没有埋点就只能凭用户反馈猜。
// 它同时是 C3 播放器优化的前置：无基线就无法判断优化是否有效。
//
// 为什么是内存快照而不是写日志：
// 现有 app.log 是 5MB 滚动的播放事件日志，聚合埋点是高频采样（每源每轮一次），
// 写进去会把播放日志冲掉，也没人会去翻。诊断页要的是「此刻的分布」，
// 内存态足够，且不占磁盘。
//
// 口径约定：
//   - 耗时只统计真实取数（网络/模块调用），不含排队等待；
//   - 成功率按「调用次数」算，不按条目数——空目录是成功的调用；
//   - 缓存命中率按「查询次数」算，未声明 cacheKey 的请求不计入分母。

// aggregateTraceID 生成一次聚合的唯一标识，贯穿该轮所有源的埋点与日志。
//
// 前端传的 GroupID 不能当 traceID 用：它可能为空（instant / 后台刷新路径），
// 也可能跨轮复用（同一个 groupId 会被 partial + refine 两次请求沿用）。
var aggregateTraceSeq atomic.Uint64

func newAggregateTraceID() string {
	return time.Now().UTC().Format("20060102T150405") + "-" +
		formatUint(aggregateTraceSeq.Add(1))
}

// formatUint 避免为了一处格式化引入 strconv（diagnostics.go 已在用，但埋点
// 刻意不依赖它——保持这个文件自包含，改动时不必担心牵动日志模块）。
func formatUint(value uint64) string {
	if value == 0 {
		return "0"
	}
	var buf [20]byte
	index := len(buf)
	for value > 0 {
		index--
		buf[index] = byte('0' + value%10)
		value /= 10
	}
	return string(buf[index:])
}

// sourceMetric 是单个源的累计指标。
type sourceMetric struct {
	Calls       int64  `json:"calls"`
	Failures    int64  `json:"failures"`
	Items       int64  `json:"items"`
	TotalMS     int64  `json:"totalMs"`
	MaxMS       int64  `json:"maxMs"`
	LastMS      int64  `json:"lastMs"`
	LastError   string `json:"lastError,omitempty"`
	LastTraceID string `json:"lastTraceId,omitempty"`
	// Skipped 是因熔断被跳过的次数。熔断状态本身不缓存在这里——
	// 它随时间自愈，存一份快照会与诊断页看到的那一刻不符。
	Skipped int64 `json:"skipped"`
}

// avgMS 返回平均耗时（毫秒），无调用时返回 0。
func (m sourceMetric) avgMS() int64 {
	if m.Calls == 0 {
		return 0
	}
	return m.TotalMS / m.Calls
}

// successRate 返回成功率（0~1），无调用时返回 0。
func (m sourceMetric) successRate() float64 {
	if m.Calls == 0 {
		return 0
	}
	return float64(m.Calls-m.Failures) / float64(m.Calls)
}

// aggregateMetrics 是聚合埋点的内存态单例。
var aggregateMetrics = struct {
	sync.RWMutex
	sources map[string]*sourceMetric
	rounds  int64
	// roundTotalMS 累计每轮的端到端耗时（含排队），与单源耗时区分开。
	roundTotalMS int64
	roundMaxMS   int64
	// cacheHits / cacheMisses 统计缓存查询命中情况。
	cacheHits   int64
	cacheMisses int64
	// vmPeak 是观测到的 goja 实例峰值，用于调优 moduleGlobalVMBudget。
	vmPeak int64
	// breakerSkips 是熔断跳过的总次数。
	breakerSkips int64
}{sources: map[string]*sourceMetric{}}

// metricFor 返回该源的指标，按需创建。调用方需持有写锁。
func metricFor(source string) *sourceMetric {
	if aggregateMetrics.sources == nil {
		aggregateMetrics.sources = map[string]*sourceMetric{}
	}
	item, ok := aggregateMetrics.sources[source]
	if !ok {
		item = &sourceMetric{}
		aggregateMetrics.sources[source] = item
	}
	return item
}

// resetAggregateMetrics 清空全部埋点，仅供测试使用。
func resetAggregateMetrics() {
	aggregateMetrics.Lock()
	defer aggregateMetrics.Unlock()
	aggregateMetrics.sources = map[string]*sourceMetric{}
	aggregateMetrics.rounds = 0
	aggregateMetrics.roundTotalMS = 0
	aggregateMetrics.roundMaxMS = 0
	aggregateMetrics.cacheHits = 0
	aggregateMetrics.cacheMisses = 0
	aggregateMetrics.vmPeak = 0
	aggregateMetrics.breakerSkips = 0
	// 池命中计数是全局原子量，不随快照清空就会让测试之间互相污染。
	modulePoolHits.Store(0)
	modulePoolMisses.Store(0)
}

// recordSourceCall 记录单源一次真实取数的结果。
//
// elapsed 只含取数本身，不含排队：排队时间算进去会让「排在慢源后面」的
// 健康源看起来也慢，诊断页就分不清谁真的有问题。
func recordSourceCall(source, traceID string, elapsed time.Duration, items int, err error) {
	ms := elapsed.Milliseconds()
	aggregateMetrics.Lock()
	defer aggregateMetrics.Unlock()
	item := metricFor(source)
	item.Calls++
	item.TotalMS += ms
	item.LastMS = ms
	if ms > item.MaxMS {
		item.MaxMS = ms
	}
	item.LastTraceID = traceID
	if err != nil {
		item.Failures++
		item.LastError = truncate(publicError(err).Error(), 256)
		return
	}
	item.Items += int64(items)
	item.LastError = ""
}

// recordSourceSkipped 记录该源因熔断被跳过。
func recordSourceSkipped(source string) {
	aggregateMetrics.Lock()
	defer aggregateMetrics.Unlock()
	metricFor(source).Skipped++
	aggregateMetrics.breakerSkips++
}

// recordAggregateRound 记录一整轮聚合的端到端耗时。
func recordAggregateRound(elapsed time.Duration) {
	ms := elapsed.Milliseconds()
	aggregateMetrics.Lock()
	defer aggregateMetrics.Unlock()
	aggregateMetrics.rounds++
	aggregateMetrics.roundTotalMS += ms
	if ms > aggregateMetrics.roundMaxMS {
		aggregateMetrics.roundMaxMS = ms
	}
}

// recordCacheLookup 记录一次缓存查询的命中与否。
func recordCacheLookup(hit bool) {
	aggregateMetrics.Lock()
	defer aggregateMetrics.Unlock()
	if hit {
		aggregateMetrics.cacheHits++
		return
	}
	aggregateMetrics.cacheMisses++
}

// observeVMPeak 采样 goja 实例数，维护峰值。
//
// 在聚合取数前后各采一次：取数正是实例增长的时刻，只在别处采样会漏掉峰值。
func observeVMPeak() {
	live := moduleLiveVMs.Load()
	aggregateMetrics.Lock()
	defer aggregateMetrics.Unlock()
	if live > aggregateMetrics.vmPeak {
		aggregateMetrics.vmPeak = live
	}
}

// diagnosticSource 是诊断页展示的单源条目。
type diagnosticSource struct {
	Source      string  `json:"source"`
	Calls       int64   `json:"calls"`
	Failures    int64   `json:"failures"`
	SuccessRate float64 `json:"successRate"`
	Items       int64   `json:"items"`
	AvgMS       int64   `json:"avgMs"`
	MaxMS       int64   `json:"maxMs"`
	LastMS      int64   `json:"lastMs"`
	Skipped     int64   `json:"skipped"`
	BreakerOpen bool    `json:"breakerOpen"`
	LastError   string  `json:"lastError,omitempty"`
	LastTraceID string  `json:"lastTraceId,omitempty"`
}

// diagnosticSnapshot 是诊断页拿到的完整快照。
type diagnosticSnapshot struct {
	// GeneratedAt 让用户上报时能看出数据是什么时候的。
	GeneratedAt string `json:"generatedAt"`
	// JSEngine 是编译期选定的 JS 引擎（goja / moejs）。灰度期按它归因失败率，
	// 否则两个构建产物的诊断数据混在一起没法比较。
	JSEngine   string `json:"jsEngine"`
	Rounds     int64  `json:"rounds"`
	RoundAvgMS int64  `json:"roundAvgMs"`
	RoundMaxMS int64  `json:"roundMaxMs"`
	// CacheHitRate 是缓存命中率（0~1）；从未查询过缓存时为 -1，
	// 避免把「没有数据」显示成「命中率 0%」。
	CacheHitRate float64 `json:"cacheHitRate"`
	CacheHits    int64   `json:"cacheHits"`
	CacheMisses  int64   `json:"cacheMisses"`
	VMPeak       int64   `json:"vmPeak"`
	VMBudget     int64   `json:"vmBudget"`
	VMLive       int64   `json:"vmLive"`
	// PoolHitRate 是 goja 实例池的复用率（0~1）；从未取过实例时为 -1。
	// 与 CacheHitRate 一样，-1 表示「没有数据」而不是「命中 0%」。
	PoolHitRate  float64  `json:"poolHitRate"`
	PoolHits     int64    `json:"poolHits"`
	PoolMisses   int64    `json:"poolMisses"`
	BreakerSkips int64    `json:"breakerSkips"`
	BreakerOpen  []string `json:"breakerOpen,omitempty"`
	// Sources 按平均耗时降序，诊断页第一眼就该看到最慢的源。
	Sources []diagnosticSource `json:"sources"`
}

// aggregateDiagnosticSnapshot 生成当前埋点快照。
func aggregateDiagnosticSnapshot() diagnosticSnapshot {
	aggregateMetrics.RLock()
	defer aggregateMetrics.RUnlock()

	snapshot := diagnosticSnapshot{
		GeneratedAt:  time.Now().Format(time.RFC3339),
		JSEngine:     jsEngineName,
		Rounds:       aggregateMetrics.rounds,
		RoundMaxMS:   aggregateMetrics.roundMaxMS,
		CacheHits:    aggregateMetrics.cacheHits,
		CacheMisses:  aggregateMetrics.cacheMisses,
		VMPeak:       aggregateMetrics.vmPeak,
		VMBudget:     moduleGlobalVMBudget,
		VMLive:       moduleLiveVMs.Load(),
		PoolHits:     modulePoolHits.Load(),
		PoolMisses:   modulePoolMisses.Load(),
		BreakerSkips: aggregateMetrics.breakerSkips,
		BreakerOpen:  sourceBreakerOpenSources(),
	}
	if snapshot.Rounds > 0 {
		snapshot.RoundAvgMS = aggregateMetrics.roundTotalMS / snapshot.Rounds
	}
	total := snapshot.CacheHits + snapshot.CacheMisses
	if total == 0 {
		snapshot.CacheHitRate = -1
	} else {
		snapshot.CacheHitRate = float64(snapshot.CacheHits) / float64(total)
	}
	acquires := snapshot.PoolHits + snapshot.PoolMisses
	if acquires == 0 {
		snapshot.PoolHitRate = -1
	} else {
		snapshot.PoolHitRate = float64(snapshot.PoolHits) / float64(acquires)
	}

	open := map[string]bool{}
	for _, name := range sourceBreakerOpenSources() {
		open[name] = true
	}
	for name, item := range aggregateMetrics.sources {
		snapshot.Sources = append(snapshot.Sources, diagnosticSource{
			Source:      name,
			Calls:       item.Calls,
			Failures:    item.Failures,
			SuccessRate: item.successRate(),
			Items:       item.Items,
			AvgMS:       item.avgMS(),
			MaxMS:       item.MaxMS,
			LastMS:      item.LastMS,
			Skipped:     item.Skipped,
			BreakerOpen: open[name],
			LastError:   item.LastError,
			LastTraceID: item.LastTraceID,
		})
	}
	// 平均耗时降序；耗时相同按源名，保证快照稳定可比。
	for i := 1; i < len(snapshot.Sources); i++ {
		for j := i; j > 0; j-- {
			left, right := snapshot.Sources[j-1], snapshot.Sources[j]
			if left.AvgMS < right.AvgMS || (left.AvgMS == right.AvgMS && left.Source > right.Source) {
				snapshot.Sources[j-1], snapshot.Sources[j] = snapshot.Sources[j], snapshot.Sources[j-1]
				continue
			}
			break
		}
	}
	return snapshot
}
