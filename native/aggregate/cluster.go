package aggregate

import (
	"sort"
	"strings"
)

// Entry 是参与聚合的一条源内条目：只要来源与标题就能决定归组。
type Entry struct {
	Source string
	Title  string
}

// Group 是一组被判定为「同一部作品」的条目，Entries 是输入下标，保持输入顺序。
type Group struct {
	Key     string
	Entries []int
}

// Cluster 把多源条目按剧名归组。
//
// 两步：
//  1. 精确归组——归一化键完全相同直接同组（「第2季」「全集高清」「繁体」都在这一步消失）
//  2. 模糊归组——键不同的组之间用 Match 再判一次，命中就并组（「词序重排」「多一个之」）
//
// 顺序敏感：第一步按输入顺序，第二步按键的字典序找第一个匹配组，
// 因此同样的输入永远得到同样的分组，便于用例断言与线上复现。
//
// 单源内同键只保留第一条：站源常把一个剧分成上下部重复上架，
// 全收进来会把 sourceCount 算成多个来源。
func Cluster(entries []Entry) []Group {
	seen := map[string]map[string]bool{}
	order := make([]string, 0, len(entries))
	buckets := map[string][]int{}
	for index, entry := range entries {
		if IsGeneric(entry.Title) {
			continue
		}
		key := Key(entry.Title)
		if key == "" {
			continue
		}
		source := strings.ToLower(strings.TrimSpace(entry.Source))
		if seen[source] == nil {
			seen[source] = map[string]bool{}
		}
		if seen[source][key] {
			continue
		}
		seen[source][key] = true
		if _, ok := buckets[key]; !ok {
			order = append(order, key)
		}
		buckets[key] = append(buckets[key], index)
	}

	sort.Strings(order)
	groups := make([]Group, 0, len(order))
	// representative 是每个已建组的代表键，按建组顺序递增。
	representative := make([]string, 0, len(order))
	for _, key := range order {
		attached := false
		for position, rep := range representative {
			if keyWithinBand(key, rep) && Match(key, rep) {
				groups[position].Entries = append(groups[position].Entries, buckets[key]...)
				attached = true
				break
			}
		}
		if attached {
			continue
		}
		representative = append(representative, key)
		groups = append(groups, Group{Key: key, Entries: buckets[key]})
	}
	return groups
}

// keyWithinBand 用长度差先筛一遍：差得太多的一对不值得跑相似度。
// 与 Match 内部的长度守卫同源，这里只是提前剪枝，不改变判定结果。
func keyWithinBand(left, right string) bool {
	short, long := left, right
	if len(short) > len(long) {
		short, long = long, short
	}
	if long == "" {
		return false
	}
	return float64(len(long)-len(short))/float64(len(long)) <= LengthRatioGuard
}
