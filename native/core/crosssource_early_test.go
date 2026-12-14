package core

import (
	"context"
	"testing"
)

// 换源交付的判定：全集可播且无 VIP。命中即可返回，不必等其余候选。
func TestCrossSourceIsComplete(t *testing.T) {
	cases := []struct {
		name      string
		candidate crossSourceCandidate
		want      bool
	}{
		{"全集无 VIP", crossSourceCandidate{Playable: true, LastPlayable: true, VIPEpisodes: 0}, true},
		{"末集不可播", crossSourceCandidate{Playable: true, LastPlayable: false}, false},
		{"首集不可播", crossSourceCandidate{Playable: false, LastPlayable: true}, false},
		{"有 VIP 集", crossSourceCandidate{Playable: true, LastPlayable: true, VIPEpisodes: 3}, false},
	}
	for _, item := range cases {
		if got := crossSourceIsComplete(item.candidate); got != item.want {
			t.Fatalf("%s：期望 %v，得到 %v", item.name, item.want, got)
		}
	}
}

// record 落盘的候选要能按入队顺序取回，且跳过 ctx 取消留下的零值。
func TestCrossSourceRunSnapshotKeepsOrderAndSkipsEmpty(t *testing.T) {
	run := &crossSourceRun{
		candidates: map[int]crossSourceCandidate{},
		errors:     map[string]string{},
	}
	run.record(crossSourceCandidate{ID: "a", Source: "s1", Score: 10})
	run.record(crossSourceCandidate{ID: "", Source: "s2"}) // ctx 取消留下的零值
	run.record(crossSourceCandidate{ID: "b", Source: "s3", Score: 30})

	got := run.snapshotCandidates()
	if len(got) != 2 {
		t.Fatalf("零值候选应被跳过，得到 %d 个", len(got))
	}
	if got[0].ID != "a" || got[1].ID != "b" {
		t.Fatalf("应按入队顺序返回，得到 %s → %s", got[0].ID, got[1].ID)
	}
	// 快照按分数排序：分高的在前。
	result := run.snapshot()
	if len(result.Candidates) != 2 || result.Candidates[0].ID != "b" {
		t.Fatalf("应按分数降序，得到 %+v", result.Candidates)
	}
}

// 失败站源要进 Errors，前端据此提示「哪些源没响应」。
func TestCrossSourceRunCollectsErrors(t *testing.T) {
	run := &crossSourceRun{
		candidates: map[int]crossSourceCandidate{},
		errors:     map[string]string{},
		result:     crossSourceResult{Query: "测试"},
	}
	run.fail("slow", context.DeadlineExceeded)
	result := run.snapshot()
	if result.Errors["slow"] == "" {
		t.Fatalf("失败站源应记录原因，得到 %+v", result.Errors)
	}
}

// 聚合并发按全局 VM 预算算：预算宽裕时放大，紧张时收窄，但绝不为 0。
func TestAggregateWorkersFollowVMBudget(t *testing.T) {
	saved := moduleLiveVMs.Load()
	defer moduleLiveVMs.Store(saved)

	moduleLiveVMs.Store(0)
	if got := aggregateWorkers(); got != aggregateSourceWorkersMax {
		t.Fatalf("预算宽裕时应放到 %d 路，得到 %d", aggregateSourceWorkersMax, got)
	}
	moduleLiveVMs.Store(moduleGlobalVMBudget)
	if got := aggregateWorkers(); got != aggregateSourceWorkersMin {
		t.Fatalf("预算打满时应收窄到 %d 路，得到 %d", aggregateSourceWorkersMin, got)
	}
	// 超出预算也不能降为 0：那样整页永远出不来。
	moduleLiveVMs.Store(moduleGlobalVMBudget * 4)
	if got := aggregateWorkers(); got < aggregateSourceWorkersMin {
		t.Fatalf("并发不得低于 %d，得到 %d", aggregateSourceWorkersMin, got)
	}
}
