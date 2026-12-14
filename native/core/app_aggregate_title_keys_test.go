package core

import (
	"reflect"
	"sort"
	"testing"
	"weft/native/aggregate"
)

func TestAggregateTitleKeysSingleMember(t *testing.T) {
	perSource := map[string][]nativeDrama{
		"hongguo": {{ID: "hongguo:1", Source: "hongguo", Title: "总裁夫人 全集", Episodes: 10}},
	}
	items := aggregateByTitle(perSource, false)
	if len(items) != 1 {
		t.Fatalf("items = %d", len(items))
	}
	want := []string{aggregate.Key("总裁夫人")}
	if !reflect.DeepEqual(items[0].TitleKeys, want) {
		t.Fatalf("TitleKeys = %v, want %v", items[0].TitleKeys, want)
	}
}

func TestAggregateTitleKeysCoversFuzzyGroup(t *testing.T) {
	perSource := map[string][]nativeDrama{
		"hongguo": {{ID: "hongguo:1", Source: "hongguo", Title: "我的总裁老公大人", Episodes: 10}},
		"yeguo":   {{ID: "yeguo:1", Source: "yeguo", Title: "总裁老公大人我的", Episodes: 12}},
	}
	items := aggregateByTitle(perSource, false)
	if len(items) != 1 {
		t.Fatalf("模糊并组后应只有 1 张卡，得到 %d", len(items))
	}
	keys := items[0].TitleKeys
	want := []string{aggregate.Key("我的总裁老公大人"), aggregate.Key("总裁老公大人我的")}
	sort.Strings(want)
	if !reflect.DeepEqual(keys, want) {
		t.Fatalf("TitleKeys = %v, want %v", keys, want)
	}
}
