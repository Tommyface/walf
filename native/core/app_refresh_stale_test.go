package core

import (
	"context"
	"strings"
	"testing"
)

// stale-while-revalidate：刷新请求先用本地快照回一屏，后台再拉新数据。
// 三条用例分别锁住「有快照」「没快照」「force 强制走网络」三种路径。

func withRefreshHook(t *testing.T) *int {
	t.Helper()
	calls := 0
	aggregateRefreshHook = func(engine *nativeEngine, input nativeInput) {
		calls++
		if input.Mode != "refresh" {
			t.Errorf("后台刷新收到的 mode 应为 refresh，得到 %q", input.Mode)
		}
	}
	t.Cleanup(func() { aggregateRefreshHook = nil })
	return &calls
}

func TestRefreshServesStaleAndSchedules(t *testing.T) {
	calls := withRefreshHook(t)
	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{
		"stale-hongguo": {
			{ID: "stale-hongguo:1", Source: "stale-hongguo", SourceID: "1", Title: "总裁夫人", Episodes: 80},
		},
	}, transport)
	result, err := engine.nativeAggregateCatalog(context.Background(), nativeInput{
		Mode: "refresh", Sources: []string{"stale-hongguo"},
	})
	if err != nil {
		t.Fatalf("刷新不该在主线程报错：%v", err)
	}
	if !result.Cached || !result.Stale {
		t.Fatalf("应返回 stale 快照：cached=%v stale=%v", result.Cached, result.Stale)
	}
	if len(result.Items) != 1 {
		t.Fatalf("应有 1 张卡，得到 %d", len(result.Items))
	}
	if strings.Contains(result.Warning, "后台更新") {
		t.Fatalf("不应再展示正在后台更新的提示，得到 %q", result.Warning)
	}
	if got := transport.count(); got != 0 {
		t.Fatalf("刷新期间首屏发了 %d 次请求，必须为 0", got)
	}
	if *calls != 1 {
		t.Fatalf("后台刷新应调度 1 次，实际 %d", *calls)
	}
}

func TestRefreshWithNoCacheDoesNotServeStale(t *testing.T) {
	calls := withRefreshHook(t)
	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{}, transport)
	result, err := engine.nativeAggregateCatalog(context.Background(), nativeInput{
		Mode: "refresh", Sources: []string{"stale-empty"},
	})
	if err != nil {
		t.Fatalf("空缓存刷新不该报错：%v", err)
	}
	if result.Stale {
		t.Fatal("没有本地快照时不该标记 stale")
	}
	if *calls != 0 {
		t.Fatalf("没有快照时不该调度后台刷新，实际 %d 次", *calls)
	}
	if len(result.Items) != 0 {
		t.Fatalf("没有快照时不该凭空造出卡片，得到 %d", len(result.Items))
	}
}

func TestForceModeBypassesStaleSnapshot(t *testing.T) {
	calls := withRefreshHook(t)
	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{
		"force-hongguo": {
			{ID: "force-hongguo:1", Source: "force-hongguo", SourceID: "1", Title: "闪婚总裁大人", Episodes: 30},
		},
	}, transport)
	result, err := engine.nativeAggregateCatalog(context.Background(), nativeInput{
		Mode: "force", Sources: []string{"force-hongguo"},
	})
	if err != nil {
		t.Fatalf("force 不该报错：%v", err)
	}
	if result.Stale {
		t.Fatal("force 必须绕过快照")
	}
	if *calls != 0 {
		t.Fatalf("force 不该调度后台刷新，实际 %d 次", *calls)
	}
	// 这个测试源没有真实实现，所以网络路径拿不到卡片；
	// 关键在于它没把内存里已有的快照端出来。
	if len(result.Items) != 0 {
		t.Fatalf("force 绕过快照后不应拿到旧卡片，得到 %d", len(result.Items))
	}
}

func TestRefineBypassesStaleSnapshot(t *testing.T) {
	calls := withRefreshHook(t)
	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{
		"refine-hongguo": {
			{ID: "refine-hongguo:1", Source: "refine-hongguo", SourceID: "1", Title: "替身甜妻", Episodes: 20},
		},
	}, transport)
	result, err := engine.nativeAggregateCatalog(context.Background(), nativeInput{
		Mode: "refresh", Refine: true, Sources: []string{"refine-hongguo"},
	})
	if err != nil {
		t.Fatalf("refine 不该报错：%v", err)
	}
	if result.Stale {
		t.Fatal("refine 是后台补拉，必须绕过快照")
	}
	if *calls != 0 {
		t.Fatalf("refine 不该再调度一轮后台刷新，实际 %d 次", *calls)
	}
}
