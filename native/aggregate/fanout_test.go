package aggregate

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func TestFanoutRunsAllTasksAndCollectsFailures(t *testing.T) {
	var counter int32
	tasks := []Task{
		{Name: "hongguo", Run: func(context.Context) error { atomic.AddInt32(&counter, 1); return nil }},
		{Name: "huangdou", Run: func(context.Context) error { atomic.AddInt32(&counter, 1); return errors.New("站点 502") }},
		{Name: "yeguo", Run: func(context.Context) error { atomic.AddInt32(&counter, 1); return nil }},
	}
	failures := Fanout(context.Background(), tasks, 3, time.Second)
	if atomic.LoadInt32(&counter) != 3 {
		t.Fatalf("应跑满 3 路，实际 %d", counter)
	}
	if len(failures) != 1 || failures[0].Source != "huangdou" {
		t.Fatalf("应只记录 huangdou 一路失败，得到 %+v", failures)
	}
	if failures[0].Message != "站点 502" {
		t.Fatalf("失败原因应为原文，得到 %q", failures[0].Message)
	}
}

func TestFanoutAppliesPerTaskTimeout(t *testing.T) {
	blocked := make(chan struct{})
	defer close(blocked)
	slow := Task{Name: "slow", Run: func(ctx context.Context) error {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-blocked:
			return nil
		}
	}}
	start := time.Now()
	failures := Fanout(context.Background(), []Task{slow}, 1, 80*time.Millisecond)
	elapsed := time.Since(start)
	if len(failures) != 1 {
		t.Fatalf("超时应记为失败，得到 %+v", failures)
	}
	if elapsed > 2*time.Second {
		t.Fatalf("单路超时没有生效，耗时 %s", elapsed)
	}
}

func TestFanoutRespectsWorkerLimit(t *testing.T) {
	var active int32
	var peak int32
	tasks := make([]Task, 0, 12)
	for index := 0; index < 12; index++ {
		tasks = append(tasks, Task{Name: "src", Run: func(context.Context) error {
			now := atomic.AddInt32(&active, 1)
			for {
				old := atomic.LoadInt32(&peak)
				if now <= old || atomic.CompareAndSwapInt32(&peak, old, now) {
					break
				}
			}
			time.Sleep(10 * time.Millisecond)
			atomic.AddInt32(&active, -1)
			return nil
		}})
	}
	Fanout(context.Background(), tasks, 3, time.Second)
	if got := atomic.LoadInt32(&peak); got > 3 {
		t.Fatalf("并发上限 3 未生效，峰值 %d", got)
	}
}

func TestFanoutSkipsNilRun(t *testing.T) {
	failures := Fanout(context.Background(), []Task{{Name: "empty"}}, 2, time.Second)
	if len(failures) != 0 {
		t.Fatalf("空任务应静默跳过，得到 %+v", failures)
	}
}

func TestFailureMapShape(t *testing.T) {
	failed := FailureMap([]Failure{{Source: "hongguo", Message: "超时"}, {Source: "dsd", Message: "403"}})
	if len(failed) != 2 || failed["hongguo"] != "超时" || failed["dsd"] != "403" {
		t.Fatalf("失败映射不对：%+v", failed)
	}
	if len(FailureMap(nil)) != 0 {
		t.Fatalf("空失败列表应转成空数组")
	}
}

// onDone 必须每路都回调一次，且失败原因与失败列表一致：
// 前端靠它边到边铺卡，漏回调就是漏一张卡。
func TestFanoutObserveReportsEveryTask(t *testing.T) {
	var mu sync.Mutex
	seen := map[string]string{}
	tasks := []Task{
		{Name: "hongguo", Run: func(context.Context) error { return nil }},
		{Name: "huangdou", Run: func(context.Context) error { return errors.New("站点 502") }},
		{Name: "yeguo", Run: func(context.Context) error { return nil }},
	}
	failures := FanoutObserve(context.Background(), tasks, 3, time.Second, func(name string, err error) {
		mu.Lock()
		defer mu.Unlock()
		if err != nil {
			seen[name] = err.Error()
			return
		}
		seen[name] = ""
	})
	if len(seen) != 3 {
		t.Fatalf("三路都应回调，得到 %+v", seen)
	}
	if seen["huangdou"] != "站点 502" {
		t.Fatalf("失败原因应与失败列表一致，得到 %q", seen["huangdou"])
	}
	if len(failures) != 1 || failures[0].Source != "huangdou" {
		t.Fatalf("失败列表不应受回调影响，得到 %+v", failures)
	}
}

// 回调为 nil 时与旧版 Fanout 行为一致（不 panic）。
func TestFanoutObserveAllowsNilCallback(t *testing.T) {
	failures := FanoutObserve(context.Background(), []Task{
		{Name: "a", Run: func(context.Context) error { return nil }},
	}, 1, time.Second, nil)
	if len(failures) != 0 {
		t.Fatalf("无失败时应返回空列表，得到 %+v", failures)
	}
}
