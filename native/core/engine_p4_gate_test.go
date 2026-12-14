package core

import (
	"context"
	"os"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"testing"
)

// D1-P4 决策门的本地可复现输入。
//
// 这个文件刻意不测"moejs 更好"：它只产出四项判据里能在沙箱里拿到的三项
// ——实例池命中率、宿主 struct 的 omitempty 行为、64 实例稳态 RSS。
// P95 由 engine_bench_test.go 产出；线上池命中率仍须以诊断页为准。
//
// 两个引擎跑同一份测试：
//   go test ./core/ -run TestEngineP4 -v
//   go test -tags moejs ./core/ -run TestEngineP4 -v

const p4ModuleCode = `module.exports.catalogPage = function(page, category) {
  return { items: [], hasMore: false };
};`

// p4Manifest 给每个测试实例一个独立 ID：宿主能力里的缓存与上下文按模块隔离，
// 共用 ID 会让命中率数字混进别的测试。
func p4Manifest(id string) moduleManifest {
	adult := false
	return moduleManifest{
		ID: id, Name: "P4 门控", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: &adult,
		Capabilities: []string{"catalog"},
	}
}

// p4ReleaseProvider 把 provider 留下的空闲实例全部销毁。
//
// 不释放会污染同进程后续测试的 moduleLiveVMs 与 RSS；P4 测试要能单独跑，
// 也要能在全量 go test 里不制造新失败。
func p4ReleaseProvider(provider *jsProvider) {
	if provider == nil {
		return
	}
	for {
		select {
		case instance := <-provider.idle:
			instance.destroy()
			<-provider.slots
		default:
			return
		}
	}
}

// TestEngineP4PoolHitRate 产出稳态命中率：8 个模块各 50 次顺序调用。
//
// 首次调用必然 miss，之后都应命中空闲池；400 次调用期望 392 命中 / 8 未命中
// （98%）。这不是线上命中率，只证明"池在稳态下确实复用"，线上 >90% 的判据
// 仍须由 C2 诊断页给出。
func TestEngineP4PoolHitRate(t *testing.T) {
	resetAggregateMetrics()

	const moduleCount = 8
	const callsPerModule = 50
	providers := make([]*jsProvider, 0, moduleCount)
	defer func() {
		for _, provider := range providers {
			p4ReleaseProvider(provider)
		}
	}()

	for index := 0; index < moduleCount; index++ {
		provider, err := newTestJSProvider(p4Manifest("p4-pool-"+strconv.Itoa(index)), []byte(p4ModuleCode))
		if err != nil {
			t.Fatalf("编译 P4 模块失败：%v", err)
		}
		providers = append(providers, provider)
	}

	for _, provider := range providers {
		for call := 0; call < callsPerModule; call++ {
			var result struct {
				Items   []any `json:"items"`
				HasMore bool  `json:"hasMore"`
			}
			if err := provider.call(context.Background(), "catalogPage", &result, call, "p4"); err != nil {
				t.Fatalf("P4 调用失败：%v", err)
			}
		}
	}

	snapshot := aggregateDiagnosticSnapshot()
	wantHits := int64(moduleCount * (callsPerModule - 1))
	wantMisses := int64(moduleCount)
	if snapshot.PoolHits != wantHits || snapshot.PoolMisses != wantMisses {
		t.Fatalf("池命中计数异常：hits=%d misses=%d，want %d/%d",
			snapshot.PoolHits, snapshot.PoolMisses, wantHits, wantMisses)
	}
	t.Logf("P4: engine=%s pool_hit_rate=%.3f hits=%d misses=%d（8 模块×50 顺序调用）",
		jsEngineName, snapshot.PoolHitRate, snapshot.PoolHits, snapshot.PoolMisses)
}

// TestEngineP4OmitemptyDifference 把 P3 没触发的 omitempty 差异补成显式判据。
//
// host.catalogContext() 返回带 omitempty 的 Go struct：非聚合调用里 query /
// sourceId / groupId 为空。goja 的 TagFieldNameMapper 只映射字段名，不处理
// omitempty，所以三个空字段仍在；moejs 的 FromGo 走 JSON，空字段被省略。
// 这是一条真实行为差异，不是断言某边"正确"：两个引擎各按自身实测值断言，
// 差异本身作为 P4 不默认切换的证据。
func TestEngineP4OmitemptyDifference(t *testing.T) {
	provider, err := newTestJSProvider(p4Manifest("p4-omitempty"), []byte(`
module.exports.catalogPage = function(page, category) {
  var ctx = host.catalogContext();
  return {
    items: [{ id: "p4", title: Object.keys(ctx).sort().join(","), source: "p4" }],
    hasMore: false
  };
};`))
	if err != nil {
		t.Fatalf("编译 omitempty 模块失败：%v", err)
	}
	defer p4ReleaseProvider(provider)

	var result struct {
		Items []struct {
			Title string `json:"title"`
		} `json:"items"`
		HasMore bool `json:"hasMore"`
	}
	if err := provider.call(context.Background(), "catalogPage", &result, 2, "romance"); err != nil {
		t.Fatalf("omitempty 调用失败：%v", err)
	}
	if len(result.Items) != 1 {
		t.Fatalf("期望 1 条结果，got %d", len(result.Items))
	}
	wantByEngine := map[string]string{
		"goja":  "action,aggregate,category,groupId,page,query,sourceId",
		"moejs": "action,aggregate,category,page",
	}
	want, ok := wantByEngine[jsEngineName]
	if !ok {
		t.Fatalf("未知引擎 %q，无法判定 omitempty 差异", jsEngineName)
	}
	got := result.Items[0].Title
	if got != want {
		t.Fatalf("omitempty 键集合变化：got %q，want %q", got, want)
	}
	t.Logf("P4: engine=%s omitempty_keys=%s", jsEngineName, got)
}

// p4RSSKB 读取 Linux 进程的常驻集大小（KiB）。
//
// Runtime.Stats() 是分配计量，不是 RSS；H2 的 64 实例节省量必须看进程 RSS。
// 测试在独立进程里跑（-run TestEngineP4SteadyMemory64），前后都 FreeOSMemory，
// 让两个 tag 的 delta 尽量只反映实例本身。
func p4RSSKB() (int64, error) {
	if runtime.GOOS != "linux" {
		return 0, os.ErrNotExist
	}
	data, err := os.ReadFile("/proc/self/status")
	if err != nil {
		return 0, err
	}
	for _, line := range strings.Split(string(data), "\n") {
		fields := strings.Fields(line)
		if len(fields) >= 2 && strings.TrimSuffix(fields[0], ":") == "VmRSS" {
			return strconv.ParseInt(fields[1], 10, 64)
		}
	}
	return 0, os.ErrNotExist
}

// TestEngineP4SteadyMemory64 产出 64 实例稳态 RSS delta。
//
// 8 个 provider × 8 个实例：与 moduleInstanceMax / moduleGlobalVMBudget 的真实
// 配置一致。实例 acquire 后不回池，保持存活到读数完成。
func TestEngineP4SteadyMemory64(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("RSS 读数依赖 /proc/self/status，仅 Linux 有效")
	}

	const moduleCount = 8
	const instancesPerModule = 8
	const wantLive = moduleCount * instancesPerModule

	providers := make([]*jsProvider, 0, moduleCount)
	instances := make([]*jsInstance, 0, wantLive)
	defer func() {
		for _, instance := range instances {
			instance.destroy()
		}
		for _, provider := range providers {
			p4ReleaseProvider(provider)
		}
	}()

	// 先把 program 编译完，基线才不含"编译 code"这项一次性成本。
	for index := 0; index < moduleCount; index++ {
		provider, err := newTestJSProvider(p4Manifest("p4-mem-"+strconv.Itoa(index)), []byte(p4ModuleCode))
		if err != nil {
			t.Fatalf("编译 P4 内存模块失败：%v", err)
		}
		providers = append(providers, provider)
	}

	startLive := moduleLiveVMs.Load()
	debug.FreeOSMemory()
	before, err := p4RSSKB()
	if err != nil {
		t.Fatalf("读取基线 RSS 失败：%v", err)
	}

	for _, provider := range providers {
		for index := 0; index < instancesPerModule; index++ {
			instance, err := provider.acquire(context.Background())
			if err != nil {
				t.Fatalf("创建第 %d 个实例失败：%v", len(instances)+1, err)
			}
			instances = append(instances, instance)
		}
	}

	debug.FreeOSMemory()
	after, err := p4RSSKB()
	if err != nil {
		t.Fatalf("读取稳态 RSS 失败：%v", err)
	}
	liveDelta := moduleLiveVMs.Load() - startLive
	if liveDelta != wantLive {
		t.Fatalf("存活实例数不对：delta=%d，want %d", liveDelta, wantLive)
	}
	t.Logf("P4: engine=%s rss_before=%d KiB rss_after=%d KiB rss_delta=%d KiB live_delta=%d（8 模块×8 实例）",
		jsEngineName, before, after, after-before, liveDelta)
}
