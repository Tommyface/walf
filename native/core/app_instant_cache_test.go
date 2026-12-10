package core

import (
	"context"
	"errors"
	"net/http"
	"sync/atomic"
	"testing"
	"time"
)

// instant 模式是首屏的第一帧：只读内存里的分源目录，绝不联网。
// 这里把 Downloader 的 HTTP 客户端换成一个「一被调用就计数」的 Transport，
// 只要有任何代码在 instant 路径上发请求，用例立刻失败。
type countingTransport struct {
	calls int32
}

func (t *countingTransport) RoundTrip(*http.Request) (*http.Response, error) {
	atomic.AddInt32(&t.calls, 1)
	return nil, errors.New("instant 路径不应发起请求")
}

func (t *countingTransport) count() int { return int(atomic.LoadInt32(&t.calls)) }

func instantEngine(catalogs map[string][]nativeDrama, transport *countingTransport) *nativeEngine {
	engine := &nativeEngine{
		catalogs:      catalogs,
		catalogStates: map[string]nativeCatalogState{},
	}
	for source := range catalogs {
		engine.catalogStates[source] = nativeCatalogState{Page: 1, UpdatedAt: time.Now().Add(-time.Minute)}
	}
	if transport != nil {
		engine.downloader = &Downloader{cfg: defaultConfig(), client: &http.Client{Transport: transport}}
	}
	return engine
}

func TestInstantAggregateServesMemoryOnly(t *testing.T) {
	transport := &countingTransport{}
	catalogs := map[string][]nativeDrama{
		"hongguo": {
			{ID: "hongguo:1", Source: "hongguo", SourceID: "1", Title: "总裁夫人", Episodes: 80},
			{ID: "hongguo:2", Source: "hongguo", SourceID: "2", Title: "重生之都市修仙", Episodes: 60},
		},
		"huangdou": {
			{ID: "huangdou:9", Source: "huangdou", SourceID: "9", Title: "总裁夫人", Episodes: 70},
		},
	}
	engine := instantEngine(catalogs, transport)
	result := engine.nativeAggregateCached(nativeInput{Sources: []string{"hongguo", "huangdou"}})
	if !result.Cached {
		t.Fatal("instant 结果必须标记 Cached")
	}
	if len(result.Items) != 2 {
		t.Fatalf("应聚成 2 张卡，得到 %d", len(result.Items))
	}
	for _, item := range result.Items {
		if item.Title == "总裁夫人" && item.SourceCount != 2 {
			t.Fatalf("同名条目应合并成 2 个来源，得到 %d", item.SourceCount)
		}
	}
	if got := transport.count(); got != 0 {
		t.Fatalf("instant 模式发了 %d 次请求，必须为 0", got)
	}
}

func TestInstantModeGoesThroughCatalogEntry(t *testing.T) {
	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{
		"hongguo": {{ID: "hongguo:1", Source: "hongguo", SourceID: "1", Title: "闪婚总裁大人", Episodes: 30}},
	}, transport)
	result, err := engine.nativeAggregateCatalog(context.Background(), nativeInput{Mode: "instant", Sources: []string{"hongguo"}})
	if err != nil {
		t.Fatalf("instant 不应报错：%v", err)
	}
	if !result.Cached || len(result.Items) != 1 {
		t.Fatalf("instant 应直接给缓存，得到 cached=%v items=%d", result.Cached, len(result.Items))
	}
	if got := transport.count(); got != 0 {
		t.Fatalf("instant 模式发了 %d 次请求，必须为 0", got)
	}
}

func TestInstantModeWithEmptyCacheReturnsEmpty(t *testing.T) {
	transport := &countingTransport{}
	engine := instantEngine(map[string][]nativeDrama{}, transport)
	result, err := engine.nativeAggregateCatalog(context.Background(), nativeInput{Mode: "instant"})
	if err != nil {
		t.Fatalf("空缓存不该报错：%v", err)
	}
	if len(result.Items) != 0 {
		t.Fatalf("空缓存应返回空列表，得到 %d", len(result.Items))
	}
	if result.Items == nil {
		t.Fatal("空列表必须是空数组，不能是 nil")
	}
	if got := transport.count(); got != 0 {
		t.Fatalf("instant 模式发了 %d 次请求，必须为 0", got)
	}
}
