package core

import (
	"sort"
	"strings"
	"weft/native/aggregate"
)

func aggregateByTitle(perSource map[string][]nativeDrama, adultView bool) []nativeAggregateItem {
	return aggregateByTitleTagged(perSource, adultView, false)
}

// aggregateByTitleTagged 在 sourcesTagged 时不再按模块清单判断成人源，改用调用方给的源集合。
//
// 归组本身在 native/aggregate：这里只做「按成人视图筛源 → 摊平条目 → 拿回分组 → 组装卡片」。
// 源名先排序再摊平，否则 map 迭代顺序会让同一批数据产生不同分组顺序。
func aggregateByTitleTagged(perSource map[string][]nativeDrama, adultView, sourcesTagged bool) []nativeAggregateItem {
	sources := make([]string, 0, len(perSource))
	for source := range perSource {
		sources = append(sources, source)
	}
	sort.Strings(sources)
	entries := make([]aggregate.Entry, 0, len(sources))
	located := make([]nativeDrama, 0, len(sources))
	for _, source := range sources {
		if !sourcesTagged && sourceIsAdult(source) != adultView {
			continue
		}
		for _, item := range perSource[source] {
			entries = append(entries, aggregate.Entry{Source: source, Title: item.Title})
			located = append(located, item)
		}
	}
	groups := aggregate.Cluster(entries)
	out := make([]nativeAggregateItem, 0, len(groups))
	for _, group := range groups {
		members := make([]nativeDrama, 0, len(group.Entries))
		for _, index := range group.Entries {
			members = append(members, located[index])
		}
		entry := nativeAggregateItem{
			Key: group.Key, TitleKeys: aggregateTitleKeys(group, members),
			Title:       strings.TrimSpace(members[0].Title),
			ContentKind: aggregateKindByVote(members),
			Sources:     make([]nativeAggregateSource, 0, len(members)),
		}
		for _, item := range members {
			source := canonicalProviderSource(item.Source)
			src := nativeAggregateSource{
				Source: source, SourceID: item.SourceID, DramaID: item.ID,
				Title: item.Title, Cover: item.Cover, Episodes: item.Episodes,
				VIP: item.VIP, Playable: item.Episodes > 0,
				Adult: sourceIsAdult(source), Category: item.Category,
			}
			src.Score = src.Episodes
			if src.VIP != nil && *src.VIP {
				src.Score -= 1000
			}
			entry.Sources = append(entry.Sources, src)
			if entry.Cover == "" && item.Cover != "" {
				entry.Cover = item.Cover
			}
			if item.Episodes > entry.Episodes {
				entry.Episodes = item.Episodes
			}
		}
		sort.SliceStable(entry.Sources, func(i, j int) bool {
			a, b := entry.Sources[i], entry.Sources[j]
			if a.Playable != b.Playable {
				return a.Playable
			}
			return a.Score > b.Score
		})
		entry.SourceCount = len(entry.Sources)
		out = append(out, entry)
	}
	return out
}

// aggregateMode 归一化聚合取数策略。
func aggregateMode(mode string) string {
	switch strings.ToLower(strings.TrimSpace(mode)) {
	case "instant":
		return "instant"
	case "force":
		return "force"
	default:
		return "refresh"
	}
}

// aggregateTitleKeys 带出该组内全部归一化键，供前端跨页/增量合并判定同一部剧。
func aggregateTitleKeys(group aggregate.Group, members []nativeDrama) []string {
	seen := map[string]struct{}{}
	if group.Key != "" {
		seen[group.Key] = struct{}{}
	}
	for _, member := range members {
		if key := aggregate.Key(member.Title); key != "" {
			seen[key] = struct{}{}
		}
	}
	keys := make([]string, 0, len(seen))
	for key := range seen {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	return keys
}
