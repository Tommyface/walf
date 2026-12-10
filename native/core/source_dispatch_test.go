package core

import "testing"

func TestDispatchTablesUseKnownSourceIDs(t *testing.T) {
	known := map[string]bool{}
	for _, target := range sourceAliasTable {
		known[target] = true
	}
	check := func(name string, keys []string) {
		for _, key := range keys {
			if !known[key] {
				t.Fatalf("%s 里的 %q 不在别名表里", name, key)
			}
		}
	}
	categoryIDs := make([]string, 0, len(categoryValidators))
	for key := range categoryValidators {
		categoryIDs = append(categoryIDs, key)
	}
	check("分类校验表", categoryIDs)

	fixedIDs := make([]string, 0, len(fixedCategorySets))
	for key := range fixedCategorySets {
		fixedIDs = append(fixedIDs, key)
	}
	check("固定分类表", fixedIDs)

	fetcherIDs := make([]string, 0, len(categoryFetchers))
	for key := range categoryFetchers {
		fetcherIDs = append(fetcherIDs, key)
	}
	check("分类抓取表", fetcherIDs)

	baseIDs := make([]string, 0, len(providerBaseURLTable))
	for key := range providerBaseURLTable {
		baseIDs = append(baseIDs, key)
	}
	check("基地址表", baseIDs)

	coverIDs := make([]string, 0, len(coverAddressTable))
	for key := range coverAddressTable {
		coverIDs = append(coverIDs, key)
	}
	check("封面补齐表", coverIDs)

	metaIDs := make([]string, 0, len(extraMetadataTable))
	for key := range extraMetadataTable {
		metaIDs = append(metaIDs, key)
	}
	check("附加元数据表", metaIDs)

	searchIDs := make([]string, 0, len(crossSourceSearchTable))
	for key := range crossSourceSearchTable {
		searchIDs = append(searchIDs, key)
	}
	check("跨源搜索表", searchIDs)

	rankingIDs := make([]string, 0, len(rankingCatalogTable))
	for key := range rankingCatalogTable {
		rankingIDs = append(rankingIDs, key)
	}
	check("榜单抓取表", rankingIDs)

	for _, name := range []string{"单页榜单表", "榜单分类修正表", "榜单单页标记表", "旧快照 VIP 表", "分片应用态表"} {
		var keys []string
		switch name {
		case "单页榜单表":
			for key := range singlePageRankingBoards {
				keys = append(keys, key)
			}
		case "榜单分类修正表":
			for key := range rankingCategoryFixers {
				keys = append(keys, key)
			}
		case "榜单单页标记表":
			for key := range rankingSinglePageOnly {
				keys = append(keys, key)
			}
		case "旧快照 VIP 表":
			for key := range legacyVipDropSources {
				keys = append(keys, key)
			}
		case "分片应用态表":
			for key := range shardAppSupplements {
				keys = append(keys, key)
			}
		}
		check(name, keys)
	}

	for _, rule := range providerHostRules {
		if rule.source == "" || rule.match == nil {
			t.Fatalf("主机判定表存在空规则")
		}
		if !known[rule.source] {
			t.Fatalf("主机判定表里的 %q 不在别名表里", rule.source)
		}
	}
}

func TestProviderHostRulesResolveURLs(t *testing.T) {
	cases := map[string]string{
		"https://huangguoai.com/videos":           sourceHuangguoAI,
		"https://thu.agdkczeyx.cc/x":              sourceHuangguoAI,
		"https://huangguo.video/series/1":         sourceHuangguoVideo,
		"https://tideember.cc/a":                  sourceHuangdou,
		"https://api.huangju.net/v":               sourceHuangju,
		"https://analyze.buxefaex.cc/api":         sourceYeguo,
		"https://www.ygdj7.com/x":                 sourceYeguo,
		"https://dsd.com.se/a":                    sourceDSD,
		"https://www.jennyhow.com/a":              sourceHanxiaoquan,
		"https://www.kuaikaw.cn/a":                sourceHema,
		"https://huakui2.com/a":                   sourceHuakui,
		"https://falpius.com/a":                   sourceHuangguoMain,
		"https://hgdhy11.com/way-home":            sourceHuangguoMain,
		"https://d2teten6pcf3ig.cloudfront.net/a": sourceHuangguoSelected,
		"https://d24dalcptr65cw.cloudfront.net/a": sourceHuangguoWelfare,
		"https://blue.xdrgcewe.cc/x":              sourceDuanju51,
	}
	for raw, want := range cases {
		if got := providerSourceForURL(raw); got != want {
			t.Fatalf("%s 反查为 %q，期望 %q", raw, got, want)
		}
	}
	if got := providerSourceForURL("not-a-url"); got != "" {
		t.Fatalf("非法地址应返回空串，得到 %q", got)
	}
}

func TestDispatchTablesHaveImplementations(t *testing.T) {
	for source, validate := range categoryValidators {
		if validate == nil {
			t.Fatalf("分类校验表 %q 为空实现", source)
		}
	}
	for source, fetch := range categoryFetchers {
		if fetch == nil {
			t.Fatalf("分类抓取表 %q 为空实现", source)
		}
		if !categorySourceKnown(source) {
			t.Fatalf("categorySourceKnown 未识别 %q", source)
		}
	}
	for source := range fixedCategorySets {
		if !categorySourceKnown(source) {
			t.Fatalf("固定分类源 %q 未被识别", source)
		}
	}
	for source, spec := range providerBaseURLTable {
		if spec.fallback == nil {
			t.Fatalf("基地址表 %q 缺 fallback", source)
		}
		if spec.fallback(source) == "" {
			t.Fatalf("基地址表 %q 的 fallback 为空", source)
		}
	}
	for source, fetch := range coverAddressTable {
		if fetch == nil {
			t.Fatalf("封面补齐表 %q 为空实现", source)
		}
	}
	for source, fill := range extraMetadataTable {
		if fill == nil {
			t.Fatalf("附加元数据表 %q 为空实现", source)
		}
	}
	if categorySourceKnown("unknown-source") {
		t.Fatalf("表外源不应有内置分类实现")
	}
}

func TestCategoryValidationFollowsTable(t *testing.T) {
	if !validNativeCategory(sourceHuangguoMain, "") || validNativeCategory(sourceHuangguoMain, "hot") {
		t.Fatalf("门户源只接受空分类")
	}
	if validNativeCategory("unknown-source", "hot") {
		t.Fatalf("表外源不接受非空分类")
	}
	if !validNativeCategory(sourceHuangguoAI, nativeAICategories[0].ID) {
		t.Fatalf("黄果 AI 分类未通过校验")
	}
	if validNativeCategory(sourceHuangguoAI, "不存在") {
		t.Fatalf("黄果 AI 接受了非法分类")
	}
	if !validNativeCategory(sourceHuangguoVideo, "12") || validNativeCategory(sourceHuangguoVideo, "abc") {
		t.Fatalf("黄果 video 分类校验应为正整数")
	}
}
