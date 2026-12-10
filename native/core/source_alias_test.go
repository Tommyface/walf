package core

import (
	"strings"
	"testing"
)

func TestSourceAliasTableShape(t *testing.T) {
	if len(sourceAliasTable) < 60 {
		t.Fatalf("别名表只有 %d 条，太少", len(sourceAliasTable))
	}
	targets := map[string]bool{}
	for key, target := range sourceAliasTable {
		if key == "" || target == "" {
			t.Fatalf("别名表存在空键或空值：%q → %q", key, target)
		}
		if key != strings.ToLower(key) {
			t.Fatalf("别名 %q 未小写", key)
		}
		if key != strings.TrimSpace(key) {
			t.Fatalf("别名 %q 带空白", key)
		}
		targets[target] = true
	}
	for target := range targets {
		if got, ok := sourceAliasTable[strings.ToLower(target)]; !ok || got != target {
			t.Fatalf("稳定 id %q 未登记自身，幂等性会破", target)
		}
	}
}

func TestSourceCanonicalIsIdempotent(t *testing.T) {
	inputs := make([]string, 0, len(sourceAliasTable)+2)
	for key := range sourceAliasTable {
		inputs = append(inputs, key, "  "+strings.ToUpper(key)+"  ")
	}
	inputs = append(inputs, "", "   ", "unknown-source")
	for _, input := range inputs {
		once := canonicalSource(input)
		twice := canonicalSource(once)
		if once != twice {
			t.Fatalf("canonicalSource 不幂等：%q → %q → %q", input, once, twice)
		}
	}
	if canonicalSource("") != "" {
		t.Fatalf("空输入必须返回空串")
	}
	if canonicalSource("unknown-source") != "unknown-source" {
		t.Fatalf("表外源必须原样返回")
	}
}

func TestSourceTablesReferenceKnownIDs(t *testing.T) {
	known := map[string]bool{}
	for _, target := range sourceAliasTable {
		known[target] = true
	}
	for source := range builtinParseSources {
		if !known[source] {
			t.Fatalf("内置解析链路源 %q 不在别名表里", source)
		}
	}
	for source := range sourceEmptyCatalogOK {
		if !known[source] {
			t.Fatalf("空目录豁免源 %q 不在别名表里", source)
		}
	}
	for source := range sourceChapterTable {
		if !known[source] {
			t.Fatalf("剧集分发表源 %q 不在别名表里", source)
		}
	}
}

func TestSourceChapterTableDispatch(t *testing.T) {
	for source, fetch := range sourceChapterTable {
		if fetch == nil {
			t.Fatalf("剧集分发表 %q 为空实现", source)
		}
		if !chapterSourceKnown(source) {
			t.Fatalf("chapterSourceKnown 未识别 %q", source)
		}
	}
	if chapterSourceKnown("unknown-source") {
		t.Fatalf("表外源不应有内置剧集实现")
	}
}

func TestBuiltinParseSourceStaysInSyncWithChapterTable(t *testing.T) {
	for source := range builtinParseSources {
		if source == sourceHuangguoAI || source == sourceHuangguoVideo {
			continue
		}
		if !chapterSourceKnown(source) {
			t.Fatalf("内置源 %q 有解析链路却没有剧集表项", source)
		}
	}
}

func TestAliasKeysForRoundTrip(t *testing.T) {
	for source := range builtinParseSources {
		keys := aliasKeysFor(source)
		if len(keys) == 0 {
			t.Fatalf("源 %q 没有任何别名", source)
		}
		for _, key := range keys {
			if canonicalSource(key) != source {
				t.Fatalf("别名 %q 回不到 %q", key, source)
			}
		}
	}
	if got := aliasTargets(); len(got) == 0 {
		t.Fatalf("aliasTargets 为空")
	}
}
