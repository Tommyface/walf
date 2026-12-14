package core

import (
	"context"
	"errors"
	"testing"
	"time"
)

func TestSourceBreakerOpensAfterConsecutiveFailures(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	if sourceBreakerOpen("demo") {
		t.Fatal("初始状态不应熔断")
	}
	for i := 0; i < sourceBreakerThreshold-1; i++ {
		sourceBreakerRecord("demo", errors.New("boom"))
		if sourceBreakerOpen("demo") {
			t.Fatalf("连续失败 %d 次不应熔断（阈值 %d）", i+1, sourceBreakerThreshold)
		}
	}
	sourceBreakerRecord("demo", errors.New("boom"))
	if !sourceBreakerOpen("demo") {
		t.Fatal("达到阈值后应熔断")
	}
	if state, consecutive := sourceBreakerSnapshot("demo"); state != breakerOpen || consecutive != sourceBreakerThreshold {
		t.Fatalf("状态应为 open 且连续失败 %d，got %v/%d", sourceBreakerThreshold, state, consecutive)
	}
}

func TestSourceBreakerResetsOnSuccess(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	// 连续失败但未达阈值时成功一次，计数必须清零——熔断看的是「连续」。
	sourceBreakerRecord("demo", errors.New("boom"))
	sourceBreakerRecord("demo", errors.New("boom"))
	sourceBreakerRecord("demo", nil)
	if _, consecutive := sourceBreakerSnapshot("demo"); consecutive != 0 {
		t.Fatalf("成功后连续计数应清零，got %d", consecutive)
	}
	// 清零后再失败两次仍不应熔断。
	sourceBreakerRecord("demo", errors.New("boom"))
	sourceBreakerRecord("demo", errors.New("boom"))
	if sourceBreakerOpen("demo") {
		t.Fatal("中间成功过，不应累计到阈值")
	}
}

func TestSourceBreakerIgnoresNonFailures(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	// 用户主动取消、熔断自身的跳过、未实现 search，都不该算源故障。
	// 否则用户切个分类就把源熔断了，或者熔断会自我强化永不恢复。
	nonFailures := []error{
		context.Canceled,
		errSourceBreakerOpen,
		errors.New("模块未导出函数 search"),
	}
	for _, err := range nonFailures {
		for i := 0; i < sourceBreakerThreshold*2; i++ {
			sourceBreakerRecord("demo", err)
		}
		if sourceBreakerOpen("demo") {
			t.Fatalf("%v 不应计入源故障", err)
		}
	}
}

func TestSourceBreakerHalfOpenRecovers(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	for i := 0; i < sourceBreakerThreshold; i++ {
		sourceBreakerRecord("demo", errors.New("boom"))
	}
	if !sourceBreakerOpen("demo") {
		t.Fatal("应已熔断")
	}

	// 打开期内一直跳过。
	if !sourceBreakerOpen("demo") {
		t.Fatal("打开期内应持续跳过")
	}

	// 把打开时间拨到过去，模拟到期。
	item := breakerFor("demo")
	item.mu.Lock()
	item.openedAt = time.Now().Add(-sourceBreakerOpenFor - time.Second)
	item.mu.Unlock()

	// 到期后放行一次探测。
	if sourceBreakerOpen("demo") {
		t.Fatal("到期后应放行一次半开探测")
	}
	// 半开期间并发来的调用仍应跳过，避免退化成全量重试。
	if !sourceBreakerOpen("demo") {
		t.Fatal("半开期间只应放行一次探测")
	}
	// 探测成功 → 完全恢复。
	sourceBreakerRecord("demo", nil)
	if sourceBreakerOpen("demo") {
		t.Fatal("探测成功后应恢复")
	}
	if state, consecutive := sourceBreakerSnapshot("demo"); state != breakerClosed || consecutive != 0 {
		t.Fatalf("恢复后应为 closed/0，got %v/%d", state, consecutive)
	}
}

func TestSourceBreakerHalfOpenFailureReopens(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	for i := 0; i < sourceBreakerThreshold; i++ {
		sourceBreakerRecord("demo", errors.New("boom"))
	}
	item := breakerFor("demo")
	item.mu.Lock()
	item.openedAt = time.Now().Add(-sourceBreakerOpenFor - time.Second)
	item.mu.Unlock()

	if sourceBreakerOpen("demo") {
		t.Fatal("到期后应放行探测")
	}
	sourceBreakerRecord("demo", errors.New("boom again"))

	// 探测失败必须立刻回到打开，而不是等下一次计数累加。
	if !sourceBreakerOpen("demo") {
		t.Fatal("半开探测失败应立刻重新熔断")
	}
	if state, _ := sourceBreakerSnapshot("demo"); state != breakerOpen {
		t.Fatalf("状态应为 open，got %v", state)
	}
}

func TestSourceBreakerIsolatesSources(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	// 核心验收：单源熔断不影响其余源。
	for i := 0; i < sourceBreakerThreshold; i++ {
		sourceBreakerRecord("broken", errors.New("boom"))
	}
	if !sourceBreakerOpen("broken") {
		t.Fatal("broken 应熔断")
	}
	if sourceBreakerOpen("healthy") {
		t.Fatal("healthy 不应受 broken 影响")
	}
	open := sourceBreakerOpenSources()
	if len(open) != 1 || open[0] != "broken" {
		t.Fatalf("打开列表应只有 broken，got %v", open)
	}
}

func TestSourceBreakerOpenSourcesSorted(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	for _, name := range []string{"zeta", "alpha", "mid"} {
		for i := 0; i < sourceBreakerThreshold; i++ {
			sourceBreakerRecord(name, errors.New("boom"))
		}
	}
	open := sourceBreakerOpenSources()
	want := []string{"alpha", "mid", "zeta"}
	if len(open) != len(want) {
		t.Fatalf("应有 %d 个打开的源，got %v", len(want), open)
	}
	for i := range want {
		if open[i] != want[i] {
			t.Fatalf("打开列表应按源名排序，want %v got %v", want, open)
		}
	}
}

// TestAggregateSkipsOpenBreaker 锁住 C1 的验收标准：
// 熔断打开的源不占 worker 名额、不发任何请求，其余源照常返回。
func TestAggregateSkipsOpenBreaker(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{}, transport)

	for i := 0; i < sourceBreakerThreshold; i++ {
		sourceBreakerRecord("broken", errors.New("boom"))
	}

	out, failed := engine.aggregateSourceItems(context.Background(),
		[]string{"broken"}, 1, "", "", nil)

	if len(out) != 0 {
		t.Fatalf("熔断源不该产出条目，got %v", out)
	}
	if reason, ok := failed["broken"]; !ok || reason != errSourceBreakerOpen.Error() {
		t.Fatalf("熔断源应进失败表并带熔断原因，got %v", failed)
	}
	if got := transport.count(); got != 0 {
		t.Fatalf("熔断源不该发起任何请求，实际 %d 次", got)
	}
}

// TestAggregateBreakerBackfillsCache 验证熔断期间首页仍有内容：
// 第一页回填本地缓存，且回填成功不算失败源。
func TestAggregateBreakerBackfillsCache(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{
		"cached": {{ID: "cached:1", Source: "cached", SourceID: "1", Title: "缓存剧", Episodes: 10}},
	}, transport)

	for i := 0; i < sourceBreakerThreshold; i++ {
		sourceBreakerRecord("cached", errors.New("boom"))
	}

	out, failed := engine.aggregateSourceItems(context.Background(),
		[]string{"cached"}, 1, "", "", nil)

	if len(out["cached"]) != 1 {
		t.Fatalf("熔断期间应回填缓存，got %v", out)
	}
	if _, ok := failed["cached"]; ok {
		t.Fatal("回填出内容的源不该算失败源，否则 SucceededSources 与列表长度对不上")
	}
	if got := transport.count(); got != 0 {
		t.Fatalf("回填缓存不该发起请求，实际 %d 次", got)
	}
}

// TestAggregateBreakerNoBackfillForSearchOrPaging 验证搜索与翻页不拿首页缓存冒充：
// nativeCached 存的是首页目录，拿它填搜索结果会给出完全无关的内容。
func TestAggregateBreakerNoBackfillForSearchOrPaging(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	for _, tc := range []struct {
		name             string
		page             int
		query            string
	}{
		{"搜索", 1, "关键词"},
		{"翻页", 2, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			resetSourceBreakers()
			transport := &countingTransport{}
			engine := instantEngine(map[string][]nativeDrama{
				"cached": {{ID: "cached:1", Source: "cached", SourceID: "1", Title: "缓存剧"}},
			}, transport)
			for i := 0; i < sourceBreakerThreshold; i++ {
				sourceBreakerRecord("cached", errors.New("boom"))
			}
			out, failed := engine.aggregateSourceItems(context.Background(),
				[]string{"cached"}, tc.page, "", tc.query, nil)
			if len(out["cached"]) != 0 {
				t.Fatalf("%s不应回填首页缓存，got %v", tc.name, out)
			}
			if _, ok := failed["cached"]; !ok {
				t.Fatalf("%s时熔断源应进失败表", tc.name)
			}
		})
	}
}

// TestAggregateBreakerEmitsOneEventPerSource 验证进度计数不超：
// emit.source 与 emit.failed 都会 done.Add(1)，同一源两个都推会让进度超过 total。
func TestAggregateBreakerEmitsOneEventPerSource(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	engine := instantEngine(map[string][]nativeDrama{
		"backfilled": {{ID: "backfilled:1", Source: "backfilled", SourceID: "1", Title: "有缓存"}},
		"empty":      {},
	}, &countingTransport{})

	for _, name := range []string{"backfilled", "empty"} {
		for i := 0; i < sourceBreakerThreshold; i++ {
			sourceBreakerRecord(name, errors.New("boom"))
		}
	}

	emit := newAggregateEmitter(nativeInput{GroupID: "g1"}, 2)
	engine.aggregateSourceItems(context.Background(),
		[]string{"backfilled", "empty"}, 1, "", "", emit)

	if done := int(emit.done.Load()); done != 2 {
		t.Fatalf("两个源应恰好推 2 条事件，got %d（超过 total 说明同一源推了两条）", done)
	}
}

// TestAggregateCatalogEndToEndBreaker 走完整的 nativeAggregateCatalog 入口，
// 确认熔断在真实聚合路径上生效，而不只是 aggregateSourceItems 单元层。
//
// 用 Refine + force 绕开结果缓存与 stale 短路，确保真的进到取数环节。
func TestAggregateCatalogEndToEndBreaker(t *testing.T) {
	resetSourceBreakers()
	t.Cleanup(resetSourceBreakers)

	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{
		"cached": {{ID: "cached:1", Source: "cached", SourceID: "1", Title: "缓存剧", Episodes: 10}},
	}, transport)

	for i := 0; i < sourceBreakerThreshold; i++ {
		sourceBreakerRecord("cached", errors.New("boom"))
	}

	result, err := engine.nativeAggregateCatalog(context.Background(), nativeInput{
		Mode: "force", Refine: true, Sources: []string{"cached"},
	})
	if err != nil {
		t.Fatalf("熔断不该让整轮聚合报错：%v", err)
	}
	// 熔断期间首页仍有内容：来自本地缓存回填。
	if len(result.Items) != 1 {
		t.Fatalf("熔断期间应回填缓存，got %d 张卡", len(result.Items))
	}
	// 被跳过的源不占名额也不发请求。
	if got := transport.count(); got != 0 {
		t.Fatalf("熔断源不该发起请求，实际 %d 次", got)
	}
	// 回填出内容的源不算失败：否则前端「5/5 已返回」与列表长度对不上。
	if _, ok := result.FailedSources["cached"]; ok {
		t.Fatalf("回填出内容的源不该进 FailedSources，got %v", result.FailedSources)
	}
	if result.SucceededSources != 1 {
		t.Fatalf("SucceededSources 应为 1，got %d", result.SucceededSources)
	}
}
