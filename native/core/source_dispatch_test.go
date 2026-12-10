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
