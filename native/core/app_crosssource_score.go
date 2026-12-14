package core

import (
	"context"
	"sort"
	"time"
)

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
