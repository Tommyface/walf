package aggregate

import (
	"context"
	"errors"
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
