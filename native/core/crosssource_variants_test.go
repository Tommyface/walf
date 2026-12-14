package core

import "testing"

// 变体上限：原来从全长逐字截短到 2 个字，一个 8 字剧名会生成 7 个变体，
// 50 个源就是 350 次搜索请求。锁住「不超过 crossSourceVariantCount」。
func TestCrossSourceQueriesVariantCap(t *testing.T) {
	titles := []string{
		"存在感：零",
		"这是一部很长的剧名测试",
		"短剧",
		"A",
		"霸道总裁的替嫁新娘",
	}
	for _, title := range titles {
		got := crossSourceQueries(title)
		if len(got) == 0 {
			t.Fatalf("%q 应至少生成原串一个变体", title)
		}
		if len(got) > crossSourceVariantCount {
			t.Fatalf("%q 生成了 %d 个变体，超过上限 %d: %+v", title, len(got), crossSourceVariantCount, got)
		}
	}
}

func TestCrossSourceQueriesKeepsOriginalFirst(t *testing.T) {
	got := crossSourceQueries("存在感：零")
	if len(got) == 0 || got[0] != "存在感：零" {
		t.Fatalf("第一个变体应是原串: %+v", got)
	}
}

// 变体必须互不相同：重复的查询只会白费一次请求。
func TestCrossSourceQueriesAreDistinct(t *testing.T) {
	got := crossSourceQueries("存在感：零")
	seen := map[string]bool{}
	for _, variant := range got {
		if seen[variant] {
			t.Fatalf("变体重复: %q in %+v", variant, got)
		}
		seen[variant] = true
	}
}

// 带副标题的剧名要能退到主干：站点对全名往往搜不到。
func TestCrossSourceQueriesIncludesTrunk(t *testing.T) {
	got := crossSourceQueries("存在感：零")
	found := false
	for _, variant := range got {
		if variant == "存在感" {
			found = true
		}
	}
	if !found {
		t.Fatalf("应包含主干「存在感」，实际: %+v", got)
	}
}
