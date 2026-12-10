package aggregate

import (
	"fmt"
	"testing"
)

// 这一组把「标题两两相似」升级成「整页卡片怎么出来」：
// 8 个源、50 部作品、每部作品在不同源上的标题写法不同，
// 断言最终卡片数、每张卡的来源分布、以及没有跨作品串组。

var scaleSources = []string{
	"hongguo", "huangdou", "yeguo", "dsd",
	"cloudfront", "huangguoai", "hema", "51duanju",
}

var scalePrefixes = []string{"总裁", "闪婚", "重生", "替身", "医妃", "穿越", "豪门", "隐婚", "先婚", "离婚"}

var scaleNouns = []string{"甜妻", "老公", "新娘", "千金", "夫人"}

// 每个源给同一部作品加不同的包装后缀，模拟真实站点的标题差异。
var scaleSuffixes = []string{"", " 全集高清", "（2026）", "第2季", " HD", " 更新至80集", " 国语", " 蓝光"}

func scaleWorkTitle(prefixIndex, nounIndex int) string {
	return scalePrefixes[prefixIndex] + scaleNouns[nounIndex]
}

// scaleDataset 构造「每部作品出现在若干源上」的数据集：
// 用 (作品序号 + 源序号) % 3 决定该源是否收录，保证来源分布不均匀，
// 这样卡片里的 sourceCount 不是常数，才能真正验证归组而不是靠等长。
func scaleDataset() ([]Entry, []int) {
	entries := make([]Entry, 0, 512)
	workOf := make([]int, 0, 512)
	workIndex := 0
	for prefixIndex := range scalePrefixes {
		for nounIndex := range scaleNouns {
			title := scaleWorkTitle(prefixIndex, nounIndex)
			for sourceIndex, source := range scaleSources {
				if (workIndex+sourceIndex)%3 == 0 {
					continue
				}
				entries = append(entries, Entry{Source: source, Title: title + scaleSuffixes[sourceIndex]})
				workOf = append(workOf, workIndex)
			}
			workIndex++
		}
	}
	return entries, workOf
}

func TestClusterScaleKeepsOneCardPerWork(t *testing.T) {
	entries, workOf := scaleDataset()
	works := len(scalePrefixes) * len(scaleNouns)
	if len(entries) < 200 {
		t.Fatalf("数据集只有 %d 条，规模不够", len(entries))
	}
	groups := Cluster(entries)
	if len(groups) != works {
		byWork := map[int]int{}
		for _, group := range groups {
			for _, index := range group.Entries {
				byWork[workOf[index]]++
			}
		}
		t.Fatalf("应得 %d 张卡，实际 %d 张；涉及作品 %d 部", works, len(groups), len(byWork))
	}
	seenWork := map[int]bool{}
	total := 0
	for _, group := range groups {
		works := map[int]bool{}
		for _, index := range group.Entries {
			works[workOf[index]] = true
		}
		if len(works) != 1 {
			names := []string{}
			for index := range group.Entries {
				names = append(names, entries[group.Entries[index]].Title)
			}
			t.Fatalf("卡片 %q 串了 %d 部作品：%v", group.Key, len(works), names)
		}
		for work := range works {
			if seenWork[work] {
				t.Fatalf("作品 %d 出现在多张卡片里", work)
			}
			seenWork[work] = true
		}
		total += len(group.Entries)
	}
	if total != len(entries) {
		t.Fatalf("归组后条目数 %d 与输入 %d 不一致", total, len(entries))
	}
}

func TestClusterScaleSourceDistribution(t *testing.T) {
	entries, workOf := scaleDataset()
	groups := Cluster(entries)
	// 每部作品的来源数应等于数据集里该作品出现的源数。
	expected := map[int]int{}
	for index, work := range workOf {
		_ = index
		expected[work]++
	}
	got := map[int]int{}
	for _, group := range groups {
		if len(group.Entries) == 0 {
			continue
		}
		work := workOf[group.Entries[0]]
		got[work] = len(group.Entries)
	}
	for work, want := range expected {
		if got[work] != want {
			t.Fatalf("作品 %d 来源数 %d，期望 %d", work, got[work], want)
		}
	}
}

func TestClusterScaleIsDeterministic(t *testing.T) {
	entries, _ := scaleDataset()
	first := Cluster(entries)
	firstKeys := make([]string, 0, len(first))
	for _, group := range first {
		firstKeys = append(firstKeys, fmt.Sprintf("%s/%d", group.Key, len(group.Entries)))
	}
	for round := 0; round < 5; round++ {
		again := Cluster(entries)
		if len(again) != len(first) {
			t.Fatalf("第 %d 次卡片数变化：%d → %d", round, len(first), len(again))
		}
		for index, group := range again {
			if firstKeys[index] != fmt.Sprintf("%s/%d", group.Key, len(group.Entries)) {
				t.Fatalf("第 %d 次第 %d 张卡变化：%s vs %s/%d", round, index, firstKeys[index], group.Key, len(group.Entries))
			}
		}
	}
}
