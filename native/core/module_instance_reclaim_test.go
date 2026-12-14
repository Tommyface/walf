package core

import (
	"testing"
	"time"

	"github.com/dop251/goja_nodejs/eventloop"
)

// newTestLoop 返回一个从未启动的 eventloop：StopNoWait 对未运行的 loop 无副作用，
// 用它测回收逻辑不必真的跑 goja。
func newTestLoop() *eventloop.EventLoop {
	return eventloop.NewEventLoop()
}

// newReclaimInstance 造一个「已计入全局预算」的测试实例。
//
// 真实实例由 newInstance 计入 moduleLiveVMs；测试夹具必须对称地先占上，
// 否则 destroy 归还预算时会把计数减成负数。
func newReclaimInstance(lastUsed time.Time) *jsInstance {
	moduleLiveVMs.Add(1)
	return &jsInstance{loop: newTestLoop(), lastUsed: lastUsed}
}

func newReclaimProvider() *jsProvider {
	return &jsProvider{
		module: &jsModule{},
		slots:  make(chan struct{}, moduleInstanceMax),
		idle:   make(chan *jsInstance, moduleInstanceMax),
	}
}

// 空闲实例超过 moduleIdleTTL 要被回收：单模块上限 8 个 × 50 个模块
// 最坏 400 个常驻 goja VM，每个都驻留一份模块代码。
func TestReclaimIdleDestroysStaleInstances(t *testing.T) {
	provider := newReclaimProvider()
	before := moduleLiveVMs.Load()

	stale := newReclaimInstance(time.Now().Add(-2 * moduleIdleTTL))
	provider.slots <- struct{}{}
	provider.idle <- stale

	provider.reclaimIdle(time.Now())

	if len(provider.idle) != 0 {
		t.Fatalf("过期实例应被回收，空闲池剩 %d 个", len(provider.idle))
	}
	if !stale.isDead() {
		t.Fatal("过期实例应被标记为 dead")
	}
	if got := moduleLiveVMs.Load(); got != before {
		t.Fatalf("回收应让出预算：之前 %d，之后 %d", before, got)
	}
	// slots 也要还回去，否则后续调用会永久排队。
	if len(provider.slots) != 0 {
		t.Fatalf("回收应归还 slot，剩 %d 个", len(provider.slots))
	}
}

// 还热着的实例不能被回收：否则每次调用都在重建 goja，得不偿失。
func TestReclaimIdleKeepsWarmInstances(t *testing.T) {
	provider := newReclaimProvider()
	warm := newReclaimInstance(time.Now())
	provider.slots <- struct{}{}
	provider.idle <- warm

	provider.reclaimIdle(time.Now())

	if len(provider.idle) != 1 {
		t.Fatalf("热实例应留在池里，空闲池剩 %d 个", len(provider.idle))
	}
	if warm.isDead() {
		t.Fatal("热实例不应被标记为 dead")
	}
	if len(provider.slots) != 1 {
		t.Fatalf("热实例应继续占用 slot，实际 %d 个", len(provider.slots))
	}
}

// 死实例即使 lastUsed 很新也要回收：留着只会让下一次调用拿到死实例。
func TestReclaimIdleDestroysDeadInstances(t *testing.T) {
	provider := newReclaimProvider()
	before := moduleLiveVMs.Load()
	dead := newReclaimInstance(time.Now())
	dead.retire()
	provider.slots <- struct{}{}
	provider.idle <- dead

	provider.reclaimIdle(time.Now())

	if len(provider.idle) != 0 {
		t.Fatalf("死实例应被回收，空闲池剩 %d 个", len(provider.idle))
	}
	if got := moduleLiveVMs.Load(); got != before {
		t.Fatalf("回收应让出预算：之前 %d，之后 %d", before, got)
	}
}

// 空池回收是安全的空操作：reclaimIdle 每次 call 前都会跑。
func TestReclaimIdleOnEmptyPool(t *testing.T) {
	provider := newReclaimProvider()
	provider.reclaimIdle(time.Now())
	if len(provider.idle) != 0 || len(provider.slots) != 0 {
		t.Fatal("空池回收不应改变任何状态")
	}
}

// 回收只动过期实例：池里冷热混着时，热的一个都不能少。
func TestReclaimIdleMixedPool(t *testing.T) {
	provider := newReclaimProvider()
	stale := newReclaimInstance(time.Now().Add(-2 * moduleIdleTTL))
	warm := newReclaimInstance(time.Now())
	provider.slots <- struct{}{}
	provider.idle <- stale
	provider.slots <- struct{}{}
	provider.idle <- warm

	provider.reclaimIdle(time.Now())

	if len(provider.idle) != 1 {
		t.Fatalf("应只留下热实例，空闲池剩 %d 个", len(provider.idle))
	}
	if warm.isDead() {
		t.Fatal("热实例不应被回收")
	}
	if !stale.isDead() {
		t.Fatal("过期实例应被回收")
	}
	if len(provider.slots) != 1 {
		t.Fatalf("应只剩一个 slot 被占用，实际 %d 个", len(provider.slots))
	}
}
