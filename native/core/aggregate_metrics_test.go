package core

import (
	"context"
	"errors"
	"testing"
	"time"
)

func TestAggregateTraceIDUnique(t *testing.T) {
	seen := map[string]bool{}
	for i := 0; i < 1000; i++ {
		id := newAggregateTraceID()
		if id == "" {
			t.Fatal("traceID 不应为空")
		}
		if seen[id] {
			t.Fatalf("traceID 重复：%s", id)
		}
		seen[id] = true
	}
}

func TestFormatUint(t *testing.T) {
	cases := map[uint64]string{0: "0", 1: "1", 9: "9", 10: "10", 12345: "12345", 1 << 40: "1099511627776"}
	for value, want := range cases {
		if got := formatUint(value); got != want {
			t.Fatalf("formatUint(%d) = %q，want %q", value, got, want)
		}
	}
}

func TestRecordSourceCallAccumulates(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	recordSourceCall("demo", "t1", 100*time.Millisecond, 5, nil)
	recordSourceCall("demo", "t2", 300*time.Millisecond, 3, nil)

	snapshot := aggregateDiagnosticSnapshot()
	if len(snapshot.Sources) != 1 {
		t.Fatalf("应有 1 个源，got %d", len(snapshot.Sources))
	}
	item := snapshot.Sources[0]
	if item.Calls != 2 || item.Items != 8 {
		t.Fatalf("调用与条目应累计：calls=%d items=%d", item.Calls, item.Items)
	}
	if item.AvgMS != 200 {
		t.Fatalf("平均耗时应为 200ms，got %d", item.AvgMS)
	}
	if item.MaxMS != 300 || item.LastMS != 300 {
		t.Fatalf("最大/最近耗时应为 300ms，got max=%d last=%d", item.MaxMS, item.LastMS)
	}
	if item.SuccessRate != 1 {
		t.Fatalf("全成功时成功率应为 1，got %v", item.SuccessRate)
	}
	if item.LastTraceID != "t2" {
		t.Fatalf("应保留最近一次 traceID，got %q", item.LastTraceID)
	}
}

func TestRecordSourceCallCountsFailure(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	recordSourceCall("demo", "t1", 50*time.Millisecond, 0, errors.New("boom"))
	recordSourceCall("demo", "t2", 50*time.Millisecond, 4, nil)

	item := aggregateDiagnosticSnapshot().Sources[0]
	if item.Failures != 1 || item.Calls != 2 {
		t.Fatalf("失败应计数：failures=%d calls=%d", item.Failures, item.Calls)
	}
	if item.SuccessRate != 0.5 {
		t.Fatalf("成功率应为 0.5，got %v", item.SuccessRate)
	}
	// 失败后成功一次，LastError 应被清掉——否则诊断页会一直显示过期错误。
	if item.LastError != "" {
		t.Fatalf("成功后 LastError 应清空，got %q", item.LastError)
	}
}

func TestSnapshotSortsBySlowest(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	recordSourceCall("fast", "t", 10*time.Millisecond, 1, nil)
	recordSourceCall("slow", "t", 900*time.Millisecond, 1, nil)
	recordSourceCall("mid", "t", 100*time.Millisecond, 1, nil)

	sources := aggregateDiagnosticSnapshot().Sources
	if len(sources) != 3 {
		t.Fatalf("应有 3 个源，got %d", len(sources))
	}
	// 诊断页第一眼要看到最慢的源。
	want := []string{"slow", "mid", "fast"}
	for i, name := range want {
		if sources[i].Source != name {
			t.Fatalf("应按平均耗时降序，want %v got %s", want, sources[i].Source)
		}
	}
}

func TestSnapshotSortsByNameWhenEqualLatency(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	// 耗时相同时按源名排序，保证两次快照可比（否则诊断页刷新会跳来跳去）。
	recordSourceCall("zeta", "t", 100*time.Millisecond, 1, nil)
	recordSourceCall("alpha", "t", 100*time.Millisecond, 1, nil)

	sources := aggregateDiagnosticSnapshot().Sources
	if sources[0].Source != "alpha" || sources[1].Source != "zeta" {
		t.Fatalf("耗时相同应按源名排序，got %s/%s", sources[0].Source, sources[1].Source)
	}
}

func TestCacheHitRateWithoutLookups(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	// 从未查询过缓存时必须是 -1 而不是 0：0 会被显示成「命中率 0%」，
	// 与「没有数据」混淆。
	snapshot := aggregateDiagnosticSnapshot()
	if snapshot.CacheHitRate != -1 {
		t.Fatalf("无查询时命中率应为 -1，got %v", snapshot.CacheHitRate)
	}
}

func TestCacheHitRate(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	recordCacheLookup(true)
	recordCacheLookup(true)
	recordCacheLookup(false)
	recordCacheLookup(false)

	snapshot := aggregateDiagnosticSnapshot()
	if snapshot.CacheHitRate != 0.5 {
		t.Fatalf("命中率应为 0.5，got %v", snapshot.CacheHitRate)
	}
	if snapshot.CacheHits != 2 || snapshot.CacheMisses != 2 {
		t.Fatalf("命中/未命中计数不符：%d/%d", snapshot.CacheHits, snapshot.CacheMisses)
	}
}

func TestSnapshotReportsBreakerState(t *testing.T) {
	resetAggregateMetrics()
	resetSourceBreakers()
	t.Cleanup(func() { resetAggregateMetrics(); resetSourceBreakers() })

	recordSourceCall("broken", "t", 10*time.Millisecond, 0, errors.New("boom"))
	recordSourceSkipped("broken")
	for i := 0; i < sourceBreakerThreshold; i++ {
		sourceBreakerRecord("broken", errors.New("boom"))
	}

	snapshot := aggregateDiagnosticSnapshot()
	item := snapshot.Sources[0]
	// 熔断状态实时查询，不缓存在埋点里：它随时间自愈，存快照会与当下不符。
	if !item.BreakerOpen {
		t.Fatal("熔断中的源应在快照里标出")
	}
	if item.Skipped != 1 {
		t.Fatalf("跳过次数应为 1，got %d", item.Skipped)
	}
	if snapshot.BreakerSkips != 1 {
		t.Fatalf("总跳过次数应为 1，got %d", snapshot.BreakerSkips)
	}
	if len(snapshot.BreakerOpen) != 1 || snapshot.BreakerOpen[0] != "broken" {
		t.Fatalf("打开列表应含 broken，got %v", snapshot.BreakerOpen)
	}
}

func TestSnapshotReportsVMPeak(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	observeVMPeak()
	snapshot := aggregateDiagnosticSnapshot()
	if snapshot.VMPeak < 0 {
		t.Fatalf("VM 峰值不应为负，got %d", snapshot.VMPeak)
	}
	if snapshot.VMBudget != moduleGlobalVMBudget {
		t.Fatalf("应带出 VM 预算供对照，got %d", snapshot.VMBudget)
	}
}

func TestRecordAggregateRound(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	recordAggregateRound(100 * time.Millisecond)
	recordAggregateRound(300 * time.Millisecond)

	snapshot := aggregateDiagnosticSnapshot()
	if snapshot.Rounds != 2 {
		t.Fatalf("轮次应为 2，got %d", snapshot.Rounds)
	}
	if snapshot.RoundAvgMS != 200 {
		t.Fatalf("整轮平均应为 200ms，got %d", snapshot.RoundAvgMS)
	}
	if snapshot.RoundMaxMS != 300 {
		t.Fatalf("整轮最大应为 300ms，got %d", snapshot.RoundMaxMS)
	}
}

func TestSnapshotEmptySources(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	snapshot := aggregateDiagnosticSnapshot()
	// 没有数据时 Sources 应为 nil 而不是空切片：JSON 省略字段比输出 [] 更省，
	// 诊断页按「无数据」处理即可。
	if snapshot.Sources != nil {
		t.Fatalf("无数据时 Sources 应为 nil，got %v", snapshot.Sources)
	}
	if snapshot.GeneratedAt == "" {
		t.Fatal("快照应带生成时间")
	}
}

// TestDiagnosticsAction 验证诊断门面真的能通过分发拿到快照。
func TestDiagnosticsAction(t *testing.T) {
	resetAggregateMetrics()
	resetSourceBreakers()
	t.Cleanup(func() { resetAggregateMetrics(); resetSourceBreakers() })

	previous := nativeState.engine
	nativeState.engine = &nativeEngine{}
	t.Cleanup(func() { nativeState.engine = previous })

	recordSourceCall("demo", "t1", 120*time.Millisecond, 3, nil)

	value, err := nativeDispatch(nativeInput{Action: "diagnostics"})
	if err != nil {
		t.Fatalf("诊断动作不应报错：%v", err)
	}
	snapshot, ok := value.(diagnosticSnapshot)
	if !ok {
		t.Fatalf("应返回诊断快照，got %T", value)
	}
	if len(snapshot.Sources) != 1 || snapshot.Sources[0].Source != "demo" {
		t.Fatalf("快照应含 demo 源，got %v", snapshot.Sources)
	}

	// reset 只清埋点，不动熔断状态：熔断自愈有 2 分钟窗口，清掉会掩盖问题。
	for i := 0; i < sourceBreakerThreshold; i++ {
		sourceBreakerRecord("demo", errors.New("boom"))
	}
	if _, err := nativeDispatch(nativeInput{Action: "diagnostics", Stage: "reset"}); err != nil {
		t.Fatalf("reset 不应报错：%v", err)
	}
	if !sourceBreakerOpen("demo") {
		t.Fatal("reset 不应清掉熔断状态")
	}
	if got := aggregateDiagnosticSnapshot(); len(got.Sources) != 0 {
		t.Fatalf("reset 后埋点应清空，got %v", got.Sources)
	}

	if _, err := nativeDispatch(nativeInput{Action: "diagnostics", Stage: "nope"}); err == nil {
		t.Fatal("未知 stage 应报错")
	}
}

// TestAggregateProducesMetrics 走真实聚合路径，确认埋点真的被采集到，
// 而不只是 recordSourceCall 这类函数各自可用。
func TestAggregateProducesMetrics(t *testing.T) {
	resetAggregateMetrics()
	resetSourceBreakers()
	t.Cleanup(func() { resetAggregateMetrics(); resetSourceBreakers() })

	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{
		"cached": {{ID: "cached:1", Source: "cached", SourceID: "1", Title: "缓存剧", Episodes: 10}},
	}, transport)

	// 熔断源走缓存回填：不发请求，但必须留下「被跳过」的痕迹，
	// 否则诊断页会以为这个源从没被调用过。
	for i := 0; i < sourceBreakerThreshold; i++ {
		sourceBreakerRecord("cached", errors.New("boom"))
	}
	if _, err := engine.nativeAggregateCatalog(context.Background(), nativeInput{
		Mode: "force", Refine: true, Sources: []string{"cached"},
	}); err != nil {
		t.Fatalf("聚合不应报错：%v", err)
	}

	snapshot := aggregateDiagnosticSnapshot()
	if snapshot.Rounds != 1 {
		t.Fatalf("应记到 1 轮聚合，got %d", snapshot.Rounds)
	}
	if len(snapshot.Sources) != 1 {
		t.Fatalf("应有 1 个源的指标，got %d", len(snapshot.Sources))
	}
	item := snapshot.Sources[0]
	if item.Source != "cached" {
		t.Fatalf("源名不符：%s", item.Source)
	}
	if item.Skipped != 1 {
		t.Fatalf("熔断跳过应计数，got %d", item.Skipped)
	}
	if !item.BreakerOpen {
		t.Fatal("熔断状态应体现在快照里")
	}
	// 被跳过的源没有真实取数，耗时不该有值——否则诊断页会把它当成慢源。
	if item.Calls != 0 {
		t.Fatalf("被跳过的源不该有调用计数，got %d", item.Calls)
	}
}

// 池命中率：没有取过实例时应为 -1（无数据），不能显示成 0%。
func TestSnapshotPoolHitRateWithoutData(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	snapshot := aggregateDiagnosticSnapshot()
	if snapshot.PoolHitRate != -1 {
		t.Fatalf("未取过实例时池命中率应为 -1，got %v", snapshot.PoolHitRate)
	}
	if snapshot.PoolHits != 0 || snapshot.PoolMisses != 0 {
		t.Fatalf("计数应为 0，got %d/%d", snapshot.PoolHits, snapshot.PoolMisses)
	}
	// 引擎名进快照：灰度期两个构建产物的诊断数据靠它区分。
	if snapshot.JSEngine != jsEngineName || snapshot.JSEngine == "" {
		t.Fatalf("快照应带当前引擎名 %q，got %q", jsEngineName, snapshot.JSEngine)
	}
}

// 池命中率按「取实例次数」算：复用一次 + 新建一次 = 50%。
//
// 这里走真实 acquire 路径而不是直接改计数器，否则测的只是加减法，
// 验证不了 acquire 里两处 hit 分支与 miss 分支是否都被覆盖。
func TestSnapshotPoolHitRateCountsAcquire(t *testing.T) {
	resetAggregateMetrics()
	t.Cleanup(resetAggregateMetrics)

	manifest := moduleManifest{ID: "pool-metric", Name: "池埋点", Version: "1.0.0", Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false)}
	code := []byte(`module.exports.catalogPage = function() { return { items: [], hasMore: false }; };`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}

	first, err := provider.acquire(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	// 首次必须新建。
	if got := modulePoolMisses.Load(); got != 1 {
		t.Fatalf("首次取实例应计一次 miss，got %d", got)
	}
	first.ctx = context.Background()
	provider.idle <- first
	second, err := provider.acquire(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if first != second {
		t.Fatal("空闲实例应被复用")
	}
	if got := modulePoolHits.Load(); got != 1 {
		t.Fatalf("复用应计一次 hit，got %d", got)
	}

	snapshot := aggregateDiagnosticSnapshot()
	if snapshot.PoolHitRate != 0.5 {
		t.Fatalf("1 命中 1 未命中，池命中率应为 0.5，got %v", snapshot.PoolHitRate)
	}
	if snapshot.PoolHits != 1 || snapshot.PoolMisses != 1 {
		t.Fatalf("计数应为 1/1，got %d/%d", snapshot.PoolHits, snapshot.PoolMisses)
	}
}
