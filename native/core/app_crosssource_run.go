package core

import (
	"context"
	"sort"
	"sync"
	"time"
)

type crossSourceRun struct {
	engine      *nativeEngine
	title       string
	input       nativeInput
	result      crossSourceResult
	groupID     string
	earlyReturn bool

	mu         sync.Mutex
	candidates map[int]crossSourceCandidate
	collected  []crossSourceFound
	errors     map[string]string
	order      int

	earlyOnce sync.Once
	earlyCh   chan struct{}
	early     bool
	searchWG  sync.WaitGroup
	detailWG  sync.WaitGroup
	matches   chan crossSourceFound
}

func (run *crossSourceRun) start(ctx context.Context) {
	run.candidates = map[int]crossSourceCandidate{}
	run.errors = map[string]string{}
	run.earlyCh = make(chan struct{})
	run.matches = make(chan crossSourceFound, crossSourceMatchBuffer)

	sources := aggregateSourceIDs()
	// 详情补全先起：它们从通道里取候选，搜索那边搜到一个就喂一个。
	for worker := 0; worker < crossSourceDetailWorkers; worker++ {
		run.detailWG.Add(1)
		go func() {
			defer run.detailWG.Done()
			for item := range run.matches {
				candidate := run.engine.crossSourceCandidate(
					ctx, item, run.result.Episodes, run.result.VIPEpisodes,
				)
				run.record(candidate)
			}
		}()
	}

	searchSem := make(chan struct{}, crossSourceSearchWorkers)
	for _, source := range sources {
		run.searchWG.Add(1)
		go func(source string) {
			defer run.searchWG.Done()
			select {
			case searchSem <- struct{}{}:
				defer func() { <-searchSem }()
			case <-ctx.Done():
				run.fail(source, ctx.Err())
				return
			}
			run.searchSource(ctx, source)
		}(source)
	}
	go func() {
		run.searchWG.Wait()
		close(run.matches)
	}()
}

// searchSource 在单个站源上跑完所有搜索变体，命中即把候选喂给详情阶段。
func (run *crossSourceRun) searchSource(ctx context.Context, source string) {
	var (
		items []Drama
		err   error
	)
	// 单个站源总预算：多变体共享 20 秒，避免一个慢源把整轮换源拖死。
	deadline := time.Now().Add(crossSourceSourceBudget)
	for _, variant := range crossSourceQueries(run.title) {
		if ctx.Err() != nil {
			break
		}
		remaining := time.Until(deadline)
		if remaining <= 0 {
			if err == nil && len(items) == 0 {
				err = context.DeadlineExceeded
			}
			break
		}
		if remaining > crossSourceVariantLimit {
			remaining = crossSourceVariantLimit
		}
		searchCtx, cancel := context.WithTimeout(ctx, remaining)
		items, err = run.engine.downloader.crossSourceSearch(searchCtx, source, variant)
		cancel()
		if err == nil && len(items) > 0 {
			break
		}
	}
	if err != nil && len(items) == 0 {
		run.fail(source, err)
		return
	}
	for _, drama := range items {
		if !crossSourceTitleMatch(run.title, drama.DisplayTitle()) {
			continue
		}
		if drama.ID == run.input.Drama.ID {
			continue
		}
		item := crossSourceFound{drama: drama, src: source}
		run.mu.Lock()
		run.collected = append(run.collected, item)
		run.mu.Unlock()
		select {
		case run.matches <- item:
		case <-ctx.Done():
			return
		}
	}
}

// record 落盘一个补完的候选，并按早返回规则决定是否立刻交付。
func (run *crossSourceRun) record(candidate crossSourceCandidate) {
	run.mu.Lock()
	index := run.order
	run.order++
	if candidate.ID != "" {
		run.candidates[index] = candidate
	}
	run.mu.Unlock()
	emitNativeEvent(nativeEvent{
		Kind: eventKindCandidate, GroupID: run.groupID, Source: candidate.Source,
		OK: candidate.Error == "", Error: candidate.Error,
		Done: len(run.snapshotCandidates()), Total: run.totalCandidates(),
		Candidates: []crossSourceCandidate{candidate},
	})
	if run.earlyReturn && crossSourceIsComplete(candidate) {
		run.earlyOnce.Do(func() { close(run.earlyCh) })
	}
}

func (run *crossSourceRun) fail(source string, err error) {
	run.mu.Lock()
	run.errors[source] = err.Error()
	run.mu.Unlock()
}

// wait 等到「出现完整候选」或「整轮跑完」，取先到者。
func (run *crossSourceRun) wait() {
	done := make(chan struct{})
	go func() {
		run.searchWG.Wait()
		run.detailWG.Wait()
		close(done)
	}()
	if !run.earlyReturn {
		<-done
		return
	}
	select {
	case <-done:
	case <-run.earlyCh:
		run.early = true
	}
}

// waitBackground 等后台剩余候选全部补完。
func (run *crossSourceRun) waitBackground() {
	run.searchWG.Wait()
	run.detailWG.Wait()
}

// snapshot 组装当前已完成的候选，按分数排序。
func (run *crossSourceRun) snapshot() crossSourceResult {
	result := run.result
	result.Candidates = run.snapshotCandidates()
	run.mu.Lock()
	result.Errors = map[string]string{}
	for source, message := range run.errors {
		result.Errors[source] = message
	}
	run.mu.Unlock()
	sort.SliceStable(result.Candidates, func(i, j int) bool {
		if result.Candidates[i].Score != result.Candidates[j].Score {
			return result.Candidates[i].Score > result.Candidates[j].Score
		}
		return result.Candidates[i].Episodes > result.Candidates[j].Episodes
	})
	return result
}

// snapshotCandidates 按入队顺序取回已完成候选（跳过 ctx 取消留下的零值）。
func (run *crossSourceRun) snapshotCandidates() []crossSourceCandidate {
	run.mu.Lock()
	defer run.mu.Unlock()
	out := make([]crossSourceCandidate, 0, len(run.candidates))
	for index := 0; index < run.order; index++ {
		if candidate, ok := run.candidates[index]; ok {
			out = append(out, candidate)
		}
	}
	return out
}

func (run *crossSourceRun) totalCandidates() int {
	run.mu.Lock()
	defer run.mu.Unlock()
	return len(run.collected)
}

// crossSourceIsComplete 判定候选是否「全集可播且无 VIP」——
// 用户换源想要的就是这个，命中即可交付，不必等其余候选。
func crossSourceIsComplete(candidate crossSourceCandidate) bool {
	return candidate.Playable && candidate.LastPlayable && candidate.VIPEpisodes == 0
}

// crossSourceCandidate 补全一个候选的真实集数、VIP 分布与首末集可播性。
//
// 单个候选失败只写进 candidate.Error，不影响其它候选——换源的价值就在于
// 「一个源不行就换下一个」，任何一个环节失败都不该让整轮换源空手而归。
