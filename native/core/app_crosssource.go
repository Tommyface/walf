package core

import (
	"context"
	"sort"
	"strings"
	"sync"
	"time"
)

// 同名换源搜索：按标题在其他站源里找同一部剧，优先挑无 VIP 且集数更全的版本。
// 目的只有一个——某站源把正片锁在服务端时，用另一站源的同名条目拿到全集。

type crossSourceCandidate struct {
	ID           string `json:"id"`
	Source       string `json:"source"`
	SourceID     string `json:"sourceId"`
	Title        string `json:"title"`
	Cover        string `json:"cover"`
	Episodes     int    `json:"episodes"`
	VIPEpisodes  int    `json:"vipEpisodes"`
	Playable     bool   `json:"playable"`
	LastPlayable bool   `json:"lastPlayable"`
	Error        string `json:"error,omitempty"`
	Score        int    `json:"score"`
}

type crossSourceResult struct {
	Query       string                 `json:"query"`
	Title       string                 `json:"title"`
	Episodes    int                    `json:"episodes"`
	VIPEpisodes int                    `json:"vipEpisodes"`
	Candidates  []crossSourceCandidate `json:"candidates"`
	Errors      map[string]string      `json:"errors,omitempty"`
	ElapsedMS   int64                  `json:"elapsedMs"`
	// Partial 为真表示「找到第一个完整候选就返回了」，
	// 其余候选仍在后台补，前端通过事件通道继续接收。
	Partial bool `json:"partial,omitempty"`
}

const (
	// crossSourceSourceBudget 是单个站源在整轮换源里的总预算。
	crossSourceSourceBudget = 20 * time.Second
	// crossSourceVariantLimit 是单次搜索变体的上限。
	crossSourceVariantLimit = 8 * time.Second
	// crossSourceVariantCount 是单源最多尝试的搜索变体数。
	//
	// 原来从全长逐字截短到 2 个字，一个 8 字剧名会生成 7 个变体，
	// 50 个源就是 350 次搜索请求——绝大多数站点对「差一个字」的查询
	// 要么返回空、要么返回一堆无关结果。保留 4 个：原串、去标点串、
	// 以及两个最常用的主干长度。
	crossSourceVariantCount = 4
	// crossSourceDetailWorkers 是补详情与探测的并发数。
	//
	// 原来串行：每个候选 25s 详情 + 30s 探测，命中 10 个候选就要 550s，
	// 而且完全不可取消。并发 3 路与搜索阶段的并发上限一致。
	crossSourceDetailWorkers = 3
	// crossSourceSearchWorkers 是搜索阶段的并发数：别把站点打急。
	crossSourceSearchWorkers = 3
	// crossSourceMatchBuffer 是搜索 → 详情补全的候选通道缓冲。
	//
	// 通道满时搜索方会阻塞在投递上，等价于「详情阶段来不及就自动给搜索降速」，
	// 不会丢候选。
	crossSourceMatchBuffer = 16
	// crossSourceBackgroundTimeout 是早返回后后台补全的时间上限。
	//
	// 早返回的整轮取数脱离了请求 ctx（请求 ctx 在返回时就被取消），
	// 必须自带上限，否则用户切走后后台会一直跑。
	crossSourceBackgroundTimeout = 120 * time.Second
)

// crossSourceOrder 是可搜索站源的固定顺序：先跑实测稳定的，再跑可能超时的。
// 运行时安装的 JS 站源模块会追加在末尾（见 moduleCrossSourceOrder）。
// 主程序不内置任何站源，换源只走用户导入的模块。
var crossSourceOrder = []string{}

// moduleCrossSourceOrder 返回已安装模块的站源 id，按注册顺序稳定排序。
func moduleCrossSourceOrder() []string {
	manifests := ModuleManifests()
	out := make([]string, 0, len(manifests))
	for _, manifest := range manifests {
		if manifest.AllowEmptyCatalog {
			continue
		}
		out = append(out, manifest.ID)
	}
	sort.Strings(out)
	return out
}

// crossSourceQueries 生成搜索变体：站点对全角标点处理不一致，
// 用原串、去标点串、以及去标点后的前 4/6 字依次尝试，命中即停。
func crossSourceQueries(title string) []string {
	seen := map[string]bool{}
	var out []string
	add := func(value string) {
		value = strings.TrimSpace(value)
		if value == "" || seen[value] {
			return
		}
		seen[value] = true
		out = append(out, value)
	}
	add(title)
	cleaned := hongguoSearchText(title)
	add(cleaned)
	// 逐字截短：站点对「存在感：零」这种带副标题的全名往往搜不到，
	// 但用主干「存在感」能命中。只取最常用的两个主干长度，
	// 再往下（3 字、2 字）命中的多半是另一部剧，收益低而请求量翻倍。
	runes := []rune(cleaned)
	for _, length := range []int{len(runes) - 1, len(runes) * 2 / 3} {
		if length >= 2 && length < len(runes) {
			add(string(runes[:length]))
		}
		if len(out) >= crossSourceVariantCount {
			break
		}
	}
	return out
}

// crossSourceTitleMatch 判定标题是否算“同一部”。
// 去掉标点空格后必须互相包含，且长度差不超过原串的一半，避免「存在感」误配「存在感：零」这种跨剧。
func crossSourceTitleMatch(query, title string) bool {
	q, t := hongguoSearchText(query), hongguoSearchText(title)
	if q == "" || t == "" {
		return false
	}
	if q == t {
		return true
	}
	short, long := q, t
	if len(short) > len(long) {
		short, long = long, short
	}
	if !strings.Contains(long, short) {
		return false
	}
	// 短串至少占长串 60%，且长度不短于 3 个字，才认作同一部。
	if len([]rune(short)) < 3 {
		return false
	}
	return float64(len([]rune(short)))/float64(len([]rune(long))) >= 0.6
}

// crossSourceFound 是一个站源搜到的同名候选。
type crossSourceFound struct {
	drama Drama
	src   string
}

func (engine *nativeEngine) nativeCrossSource(ctx context.Context, input nativeInput) (crossSourceResult, error) {
	started := time.Now()
	title := strings.TrimSpace(input.Query)
	if title == "" {
		title = strings.TrimSpace(input.Drama.Title)
	}
	if title == "" {
		return crossSourceResult{}, errCrossSourceNoTitle
	}
	result := crossSourceResult{Query: title, Title: title, Errors: map[string]string{}}
	// CachedOnly：只用已缓存的目录按标题匹配，不联网。
	// 换源页先拿它秒出候选，再走完整搜索补详情。
	if input.CachedOnly {
		return engine.crossSourceCached(input, title), nil
	}
	if input.Drama.Episodes > 0 {
		result.Episodes = input.Drama.Episodes
	}
	if input.Drama.VIP != nil && *input.Drama.VIP {
		result.VIPEpisodes = 1
	}

	// 早返回模式下，整轮取数脱离请求 ctx 独立跑完：
	// 调用方拿到第一个完整候选就返回，剩下的候选在后台继续补，
	// 每完成一个推一条事件，前端接着往列表里铺。
	workCtx := ctx
	var backgroundCancel context.CancelFunc
	if input.EarlyReturn {
		workCtx, backgroundCancel = context.WithTimeout(
			context.WithoutCancel(ctx), crossSourceBackgroundTimeout,
		)
	}

	run := &crossSourceRun{
		engine: engine, title: title, input: input, result: result,
		groupID: input.GroupID, earlyReturn: input.EarlyReturn,
	}
	run.start(workCtx)
	run.wait()
	if run.early {
		// 后台继续补：整轮结束时推一条 done 事件，前端据此停轮询。
		// 取消函数交给后台 goroutine——在这里 defer 会立刻掐掉后台取数。
		go func() {
			defer backgroundCancel()
			run.waitBackground()
			emitNativeEvent(nativeEvent{Kind: eventKindDone, GroupID: run.groupID, OK: true})
		}()
	} else if backgroundCancel != nil {
		backgroundCancel()
	}
	result = run.snapshot()
	result.Partial = run.early
	result.ElapsedMS = time.Since(started).Milliseconds()
	return result, nil
}

// crossSourceRun 是换源一轮取数的状态机。
//
// 搜索与详情补全重叠进行：过去要等所有站源搜完才开始补详情，
// 50 个源时那意味着先空等几十秒才出现第一个候选。现在搜到就立刻补，
// 详情阶段用独立的候选通道消费，搜索不再等它。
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
func (engine *nativeEngine) crossSourceCandidate(ctx context.Context, item crossSourceFound, wantEpisodes, wantVIP int) crossSourceCandidate {
	normalized := nativeNormalize(item.drama)
	candidate := crossSourceCandidate{
		ID: item.drama.ID, Source: item.src, SourceID: item.drama.SourceID,
		Title: item.drama.DisplayTitle(), Cover: normalized.Cover,
		Episodes: normalized.Episodes,
	}
	if err := ctx.Err(); err != nil {
		return candidate
	}
	detailCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	payload, err := engine.nativeDetail(detailCtx, normalized)
	cancel()
	if err != nil {
		candidate.Error = err.Error()
		candidate.Score = crossSourceScore(candidate, wantEpisodes, wantVIP)
		return candidate
	}
	detail, ok := payload.(map[string]any)
	if !ok {
		candidate.Error = "详情格式异常"
		candidate.Score = crossSourceScore(candidate, wantEpisodes, wantVIP)
		return candidate
	}
	chapters, _ := detail["chapters"].([]Chapter)
	candidate.Episodes = len(chapters)
	for _, chapter := range chapters {
		if chapter.VIP {
			candidate.VIPEpisodes++
		}
	}
	if fresh, ok := detail["drama"].(nativeDrama); ok && fresh.Cover != "" {
		candidate.Cover = fresh.Cover
	}
	if len(chapters) > 0 {
		probeCtx, probeCancel := context.WithTimeout(ctx, 30*time.Second)
		defer probeCancel()
		first := chapters[0]
		if _, err := engine.downloader.resolveProviderMedia(probeCtx, Task{DramaID: candidate.ID, Chapter: first, Index: 0}); err == nil {
			candidate.Playable = true
		} else {
			candidate.Error = err.Error()
		}
		if len(chapters) > 1 {
			last := chapters[len(chapters)-1]
			if _, err := engine.downloader.resolveProviderMedia(probeCtx, Task{DramaID: candidate.ID, Chapter: last, Index: len(chapters) - 1}); err == nil {
				candidate.LastPlayable = true
			}
		}
	}
	candidate.Score = crossSourceScore(candidate, wantEpisodes, wantVIP)
	return candidate
}

// crossSourceScore 打分：能播 > 无 VIP > 集数全 > 末集也能播。
func crossSourceScore(candidate crossSourceCandidate, wantEpisodes, wantVIP int) int {
	score := 0
	if candidate.Playable {
		score += 50
	}
	if candidate.LastPlayable {
		score += 25
	}
	if candidate.VIPEpisodes == 0 {
		score += 30
	} else {
		score -= candidate.VIPEpisodes * 3
	}
	if wantEpisodes > 0 && candidate.Episodes >= wantEpisodes {
		score += 20
	} else if candidate.Episodes > 0 {
		score += candidate.Episodes / 4
	}
	if candidate.Error != "" {
		score -= 10
	}
	return score
}

var errCrossSourceNoTitle = &crossSourceError{"缺少剧名，无法换源搜索"}

type crossSourceError struct{ message string }

func (e *crossSourceError) Error() string { return e.message }

// crossSourceCached 只在内存缓存里按归一化标题找同名剧，不发起任何请求。
func (engine *nativeEngine) crossSourceCached(input nativeInput, title string) crossSourceResult {
	key := normalizeAggregateTitle(title)
	result := crossSourceResult{Query: title, Title: title, Errors: map[string]string{}}
	if input.Drama.Episodes > 0 {
		result.Episodes = input.Drama.Episodes
	}
	if input.Drama.VIP != nil && *input.Drama.VIP {
		result.VIPEpisodes = 1
	}
	if key == "" {
		return result
	}
	engine.mu.Lock()
	snapshot := make(map[string][]nativeDrama, len(engine.catalogs))
	for source, items := range engine.catalogs {
		snapshot[source] = append([]nativeDrama{}, items...)
	}
	engine.mu.Unlock()
	for source, items := range snapshot {
		for _, item := range items {
			if item.ID == input.Drama.ID {
				continue
			}
			if normalizeAggregateTitle(item.Title) != key {
				continue
			}
			candidate := crossSourceCandidate{
				ID: item.ID, Source: source, SourceID: item.SourceID,
				Title: item.Title, Cover: item.Cover,
				Episodes: item.Episodes, Playable: item.Episodes > 0,
			}
			candidate.Score = crossSourceScore(candidate, result.Episodes, result.VIPEpisodes)
			result.Candidates = append(result.Candidates, candidate)
		}
	}
	sort.SliceStable(result.Candidates, func(i, j int) bool {
		if result.Candidates[i].Score != result.Candidates[j].Score {
			return result.Candidates[i].Score > result.Candidates[j].Score
		}
		return result.Candidates[i].Episodes > result.Candidates[j].Episodes
	})
	return result
}
