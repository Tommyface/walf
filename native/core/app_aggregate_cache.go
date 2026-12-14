package core

import (
	"sort"
	"strings"
	"time"

	"weft/native/cache"
)

// 聚合结果短期缓存。
//
// Dart 侧原来每次切换都生成一个时间戳 groupId，只用于同一次 refine 的
// 配对，跨请求没有任何复用。这里给完整的 aggregateCatalog 请求做一个
// 稳定键 + 短 TTL 的结果缓存：切回上一个类型/视图时直接命中，不联网。
//
// 容器是 native/cache 的 LRU：以前用 map 满了就随便删一个，
// 淘汰顺序不确定，切回上一个视图有时命中有时不命中。
const (
	aggregateResultCacheTTL  = 2 * time.Minute
	aggregateResultCacheSize = 64
)

var aggregateResultStore = cache.New[string, nativeAggregateResult](aggregateResultCacheSize, aggregateResultCacheTTL)

// aggregateCacheKey 用请求的实际语义字段拼键；不含 groupId（那是时间戳）。
func aggregateCacheKey(input nativeInput) string {
	sources := append([]string{}, input.Sources...)
	sort.Strings(sources)
	var b strings.Builder
	b.WriteString(strings.Join(sources, ","))
	b.WriteByte('|')
	b.WriteString(strings.TrimSpace(input.ContentKind))
	b.WriteByte('|')
	if input.AdultView {
		b.WriteByte('1')
	} else {
		b.WriteByte('0')
	}
	b.WriteByte('|')
	if input.SourcesTagged {
		b.WriteByte('1')
	}
	b.WriteByte('|')
	b.WriteString(strings.TrimSpace(input.Category))
	b.WriteByte('|')
	b.WriteString(strings.TrimSpace(input.Query))
	b.WriteByte('|')
	if input.Page > 1 {
		b.WriteByte('p')
	}
	return b.String()
}

func aggregateResultCached(key string) (nativeAggregateResult, bool) {
	return aggregateResultStore.Get(key)
}

func aggregateResultRemember(key string, result nativeAggregateResult) {
	if result.Partial || len(result.FailedSources) > 0 {
		// 部分结果 / 有源失败不能当完整缓存，否则下一轮会一直停在半成品上。
		return
	}
	aggregateResultStore.Put(key, result)
}
