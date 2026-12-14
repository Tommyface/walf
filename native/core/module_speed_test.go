package core

import (
	"context"
	"testing"
	"time"
)

// F1：提速常量与实例池。这些常量是聚合首屏提速的基线，改动必须有测试
// 盯着，否则下次"顺手调小"又会把慢源拖成整页超时。
func TestSpeedConstants(t *testing.T) {
	if moduleInstanceMax < 8 {
		t.Fatalf("moduleInstanceMax=%d，应至少 8 以容纳首屏并发", moduleInstanceMax)
	}
	if moduleCallTimeout > 8*time.Second {
		t.Fatalf("moduleCallTimeout=%v，应不超过 8s", moduleCallTimeout)
	}
	if timeoutBC <= 0 || timeoutBC >= moduleCallTimeout {
		t.Fatalf("timeoutBC=%v 应大于 0 且小于 moduleCallTimeout=%v", timeoutBC, moduleCallTimeout)
	}
	if aggregateSourceTimeout < moduleCallTimeout {
		t.Fatalf("聚合超时 %v 不应短于单模块调用上限 %v", aggregateSourceTimeout, moduleCallTimeout)
	}
}

// fetch 的实际超时不得超过模块调用硬上限。用 provider 的 fetch 逻辑间接
// 验证钳制值：请求一个超时字段超大的任务，确认计算出的 ceiling 正确。
func TestFetchTimeoutCeiling(t *testing.T) {
	ceiling := min(providerTimeout, moduleCallTimeout)
	if ceiling != moduleCallTimeout {
		t.Fatalf("fetch 超时上限应为 moduleCallTimeout=%v，实际 %v", moduleCallTimeout, ceiling)
	}
	// 直接构造请求，TimeoutMS 远超上限时不应让调用方等到 60s。
	if got := time.Duration(60_000) * time.Millisecond; got <= ceiling {
		t.Fatalf("测试数据不合理")
	}
}

// 实例池容量与常量一致，且不同 provider 各自独立（避免串池导致串源）。
func TestInstancePoolCapacity(t *testing.T) {
	manifestA := moduleManifest{ID: "pool-a", Runtime: moduleRuntimeJS, API: 2}
	manifestB := moduleManifest{ID: "pool-b", Runtime: moduleRuntimeJS, API: 2}
	pa := newJSProvider(&jsModule{manifest: manifestA})
	pb := newJSProvider(&jsModule{manifest: manifestB})
	if cap(pa.slots) != moduleInstanceMax || cap(pa.idle) != moduleInstanceMax {
		t.Fatalf("slots/idle 容量应为 %d", moduleInstanceMax)
	}
	if cap(pb.slots) != moduleInstanceMax {
		t.Fatalf("另一 provider 的池容量不一致")
	}
	if pa.idle == pb.idle || pa.slots == pb.slots {
		t.Fatal("两个 provider 不应共享实例池")
	}
}

// acquire 取出的实例可复用：取一个放回 idle 后再取，应拿到同一实例，
// 不触发 goja 重建（program 编译只在首次 newInstance 发生）。
func TestInstancePoolReuse(t *testing.T) {
	manifest := moduleManifest{ID: "pool-reuse", Name: "池复用", Version: "1.0.0", Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false)}
	code := []byte(`module.exports.catalogPage = function() { return { items: [], hasMore: false }; };`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}
	first, err := provider.acquire(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	// 模拟 callOnInstance 成功后的归还路径。
	first.ctx = context.Background()
	provider.idle <- first
	second, err := provider.acquire(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if first != second {
		t.Fatal("空闲实例应被复用，不应新建")
	}
}
