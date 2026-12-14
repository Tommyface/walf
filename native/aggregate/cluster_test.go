package aggregate

import "testing"

func groupKeys(groups []Group) []string {
	keys := make([]string, 0, len(groups))
	for _, group := range groups {
		keys = append(keys, group.Key)
	}
	return keys
}

func TestClusterMergesAcrossSources(t *testing.T) {
	entries := []Entry{
		{Source: "hongguo", Title: "总裁夫人"},
		{Source: "huangdou", Title: "总裁夫人第2季"},
		{Source: "yeguo", Title: "總裁夫人"},
	}
	groups := Cluster(entries)
	if len(groups) != 1 {
		t.Fatalf("应合并成 1 组，得到 %d 组：%v", len(groups), groupKeys(groups))
	}
	if len(groups[0].Entries) != 3 {
		t.Fatalf("组内应含 3 条，得到 %d", len(groups[0].Entries))
	}
	if groups[0].Key != "总裁夫人" {
		t.Fatalf("代表键应为 总裁夫人，得到 %q", groups[0].Key)
	}
}

func TestClusterKeepsSourcesApartWithinGroup(t *testing.T) {
	entries := []Entry{
		{Source: "hongguo", Title: "总裁夫人"},
		{Source: "hongguo", Title: "总裁夫人 全集高清"},
		{Source: "huangdou", Title: "总裁夫人"},
	}
	groups := Cluster(entries)
	if len(groups) != 1 {
		t.Fatalf("应合并成 1 组，得到 %v", groupKeys(groups))
	}
	if len(groups[0].Entries) != 2 {
		t.Fatalf("同源同键只保留一条，组内应为 2 条，得到 %d", len(groups[0].Entries))
	}
	if groups[0].Entries[0] != 0 || groups[0].Entries[1] != 2 {
		t.Fatalf("应留下第 0、2 条，得到 %v", groups[0].Entries)
	}
}

func TestClusterSkipsGenericTitles(t *testing.T) {
	entries := []Entry{
		{Source: "hongguo", Title: "1个月前"},
		{Source: "hongguo", Title: "全集完结"},
		{Source: "hongguo", Title: "总裁夫人"},
	}
	groups := Cluster(entries)
	if len(groups) != 1 || groups[0].Key != "总裁夫人" {
		t.Fatalf("占位标题应被跳过，得到 %v", groupKeys(groups))
	}
}

func TestClusterFuzzyJoinsReorderedTitles(t *testing.T) {
	entries := []Entry{
		{Source: "hongguo", Title: "我的总裁老公大人"},
		{Source: "yeguo", Title: "总裁老公大人我的"},
	}
	groups := Cluster(entries)
	if len(groups) != 1 {
		t.Fatalf("词序重排应并成 1 组，得到 %v", groupKeys(groups))
	}
}

func TestClusterKeepsNearMissApart(t *testing.T) {
	entries := []Entry{
		{Source: "hongguo", Title: "重生之都市修仙"},
		{Source: "huangdou", Title: "重生之都市修神"},
		{Source: "yeguo", Title: "总裁夫人"},
		{Source: "dsd", Title: "总裁夫人秘史"},
	}
	groups := Cluster(entries)
	if len(groups) != 4 {
		t.Fatalf("近似但不同应各自成组，得到 %d 组：%v", len(groups), groupKeys(groups))
	}
}

func TestClusterIsDeterministic(t *testing.T) {
	entries := []Entry{
		{Source: "hongguo", Title: "总裁夫人"},
		{Source: "huangdou", Title: "重生之都市修仙"},
		{Source: "yeguo", Title: "总裁夫人第2季"},
		{Source: "dsd", Title: "医妃权倾天下"},
	}
	first := groupKeys(Cluster(entries))
	for round := 0; round < 8; round++ {
		again := groupKeys(Cluster(entries))
		if len(again) != len(first) {
			t.Fatalf("第 %d 次分组数量变化：%v vs %v", round, first, again)
		}
		for i := range first {
			if again[i] != first[i] {
				t.Fatalf("第 %d 次分组顺序变化：%v vs %v", round, first, again)
			}
		}
	}
}

func TestKeyWithinBandPrunesLongPairs(t *testing.T) {
	if !keyWithinBand("总裁夫人", "总裁夫人秘史") {
		t.Fatalf("短标题不该被长度剪枝掉")
	}
	if keyWithinBand("总", "总裁夫人的秘密花园") {
		t.Fatalf("长度差过大的应被剪枝")
	}
}
