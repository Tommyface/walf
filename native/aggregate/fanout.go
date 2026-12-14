package aggregate

import (
	"context"
	"sort"
	"sync"
	"time"
)

// Task 是一路源的取数任务。Name 只用于失败归因，不参与调度决策。
type Task struct {
	Name string
	Run  func(ctx context.Context) error
}

// Failure 记录单路源的失败原因。
type Failure struct {
	Source  string
	Message string
}

// Fanout 并发跑多路取数，返回按源名排序的失败列表。
//
// 三件事固定下来，避免每个调用方各写一份：
//   - 并发上限 workers（源多时不会一次开满几百个 goroutine）
//   - 单路超时 perTask（一个慢源不拖住整页）
//   - 单路失败只记录、不影响其它源（聚合的降级靠这一条）
func Fanout(ctx context.Context, tasks []Task, workers int, perTask time.Duration) []Failure {
	return FanoutObserve(ctx, tasks, workers, perTask, nil)
}

// FanoutObserve 与 Fanout 相同，额外在每路源结束时回调 onDone。
//
// onDone 在任务 goroutine 里同步调用，调用方要保证它不阻塞：
// 聚合与换源靠它把「这一路源回来了」推给前端，边到边铺卡。
// 回调收到的 err 与失败列表里的 Message 是同一个值。
func FanoutObserve(
	ctx context.Context,
	tasks []Task,
	workers int,
	perTask time.Duration,
	onDone func(name string, err error),
) []Failure {
	if workers < 1 {
		workers = 1
	}
	var mu sync.Mutex
	failures := make([]Failure, 0, 2)
	sem := make(chan struct{}, workers)
	var wait sync.WaitGroup
	observe := func(name string, err error) {
		if onDone != nil {
			onDone(name, err)
		}
	}
	for _, task := range tasks {
		if task.Run == nil {
			continue
		}
		wait.Add(1)
		go func(item Task) {
			defer wait.Done()
			select {
			case sem <- struct{}{}:
				defer func() { <-sem }()
			case <-ctx.Done():
				mu.Lock()
				failures = append(failures, Failure{Source: item.Name, Message: ctx.Err().Error()})
				mu.Unlock()
				observe(item.Name, ctx.Err())
				return
			}
			callCtx := ctx
			cancel := func() {}
			if perTask > 0 {
				callCtx, cancel = context.WithTimeout(ctx, perTask)
			}
			err := item.Run(callCtx)
			cancel()
			observe(item.Name, err)
			if err == nil {
				return
			}
			mu.Lock()
			failures = append(failures, Failure{Source: item.Name, Message: err.Error()})
			mu.Unlock()
		}(task)
	}
	wait.Wait()
	sort.Slice(failures, func(i, j int) bool { return failures[i].Source < failures[j].Source })
	return failures
}

// FailureMap 把失败列表转成「源 → 原因」，供前端按源展示。
func FailureMap(failures []Failure) map[string]string {
	out := make(map[string]string, len(failures))
	for _, item := range failures {
		out[item.Source] = item.Message
	}
	return out
}
