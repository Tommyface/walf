package core

import (
	"context"
	"sort"
	"testing"
	"time"
)

// 引擎基准：同一份测试代码在 goja 与 -tags moejs 下各跑一次，
// 用 ns/op、alloc/op 与 P95 对比，不设通过阈值（数据供 P4 决策门用）。
//
// 两个基准都不访问网络、不读文件：输入是合成数据，测的是引擎本身
// （模块调用协议 + JSON 往返 / host.parseHtml 建树）。

const benchModuleCode = `
exports.catalogPage = async function(page, category) {
  var items = [];
  for (var i = 0; i < 20; i++) {
    var sid = category + "-" + i;
    items.push({
      id: host.dramaId(sid),
      sourceId: sid,
      title: "基准片名 " + i,
      totalEpisode: 80,
      tags: ["都市", "甜宠"],
      cover: "https://example.invalid/cover/" + i + ".jpg"
    });
  }
  return { items: items, hasMore: true };
};
`

const benchParseHtmlCode = `
var parts = [];
for (var i = 0; i < 1000; i++) {
  parts.push('<div class="item" data-id="' + i + '"><a href="/d/' + i + '">标题 ' + i +
    '</a><span class="tag">都市</span></div>');
}
var page = '<html><body><div class="list">' + parts.join('') + '</div></body></html>';

exports.parse = function() {
  var tree = host.parseHtml(page);
  return { ok: tree.children.length > 0 };
};
`

func benchManifest(id string) moduleManifest {
	adult := false
	return moduleManifest{
		ID: id, Name: "基准模块", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: &adult,
		Capabilities: []string{"catalog"},
	}
}

func newBenchProvider(b *testing.B, id, code string) *jsProvider {
	b.Helper()
	provider, err := newTestJSProvider(benchManifest(id), []byte(code))
	if err != nil {
		b.Fatalf("编译基准模块失败：%v", err)
	}
	return provider
}

// percentiles 记录每次调用的耗时并上报 P50/P95。
//
// 基准默认只给均值，而决策门看的是 P95（长尾是否变差）。
// 记录本身有几百纳秒开销，两个引擎同等承担，不影响横向对比。
func percentiles(samples []time.Duration) (p50, p95 float64) {
	if len(samples) == 0 {
		return 0, 0
	}
	sorted := append([]time.Duration(nil), samples...)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i] < sorted[j] })
	at := func(q float64) float64 {
		index := int(float64(len(sorted)-1) * q)
		return float64(sorted[index].Nanoseconds())
	}
	return at(0.50), at(0.95)
}

// BenchmarkModuleCall 测一次完整的 catalogPage 调用：JSON 入参编码、
// 事件循环调度、host.dramaId 反射桥、结果 JSON 反序列化。
func BenchmarkModuleCall(b *testing.B) {
	provider := newBenchProvider(b, "bench-call", benchModuleCode)
	ctx := context.Background()
	var result any
	// 预热一次：首次调用会创建实例并加载模块，不属于稳态成本。
	if err := provider.call(ctx, "catalogPage", &result, 1, "romance"); err != nil {
		b.Fatalf("预热失败：%v", err)
	}
	samples := make([]time.Duration, 0, b.N)
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		start := time.Now()
		if err := provider.call(ctx, "catalogPage", &result, 1, "romance"); err != nil {
			b.Fatalf("调用失败：%v", err)
		}
		samples = append(samples, time.Since(start))
	}
	b.StopTimer()
	p50, p95 := percentiles(samples)
	b.ReportMetric(p50, "p50-ns")
	b.ReportMetric(p95, "p95-ns")
}

// BenchmarkParseHtml 测 host.parseHtml 把约 80KB 合成页面转成模块可读对象树。
//
// 页面在模块加载时拼好，调用时只传一次空参，避免把大 JSON 入参的
// 编解码混进解析耗时。
func BenchmarkParseHtml(b *testing.B) {
	provider := newBenchProvider(b, "bench-parse", benchParseHtmlCode)
	ctx := context.Background()
	var result any
	if err := provider.call(ctx, "parse", &result); err != nil {
		b.Fatalf("预热失败：%v", err)
	}
	samples := make([]time.Duration, 0, b.N)
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		start := time.Now()
		if err := provider.call(ctx, "parse", &result); err != nil {
			b.Fatalf("解析失败：%v", err)
		}
		samples = append(samples, time.Since(start))
	}
	b.StopTimer()
	p50, p95 := percentiles(samples)
	b.ReportMetric(p50, "p50-ns")
	b.ReportMetric(p95, "p95-ns")
}
