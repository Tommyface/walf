package core

import "testing"

// 200 组合并用例在 native/aggregate/corpus_test.go，那边直接测算法本身，
// 不经过下载器与缓存。这里只验适配层的名字与行为没接错。

func TestAggregateTitleNormalization(t *testing.T) {
	cases := []struct{ input, want string }{
		{"总裁夫人第二季 全集高清", "总裁夫人"},
		{"總裁夫人第2季", "总裁夫人"},
		{"ＡＢＣ　(def)", "abcdef"},
		{"  重生之都市修仙  （2026）  ", "重生之都市修仙"},
	}
	for _, tc := range cases {
		if got := aggregateTitleKey(tc.input); got != tc.want {
			t.Errorf("aggregateTitleKey(%q) = %q，期望 %q", tc.input, got, tc.want)
		}
	}
}

func TestTitlesMatchPositive(t *testing.T) {
	pairs := [][2]string{
		{"总裁夫人第二季", "总裁夫人第2季"},
		{"总裁夫人", "總裁夫人"},
		{"闪婚总裁大人全集高清", "闪婚总裁大人"},
		{"我的美女老板（2026）", "我的美女老板"},
	}
	for _, pair := range pairs {
		left, right := aggregateTitleKey(pair[0]), aggregateTitleKey(pair[1])
		if !titlesMatch(left, right) {
			t.Errorf("%q 与 %q 应判为同一部（%q vs %q）", pair[0], pair[1], left, right)
		}
	}
}

func TestTitlesMatchNegative(t *testing.T) {
	pairs := [][2]string{
		{"重生之都市修仙", "重生之都市修神"},
		{"总裁夫人", "总裁的女儿"},
		{"第一集", "第二集"},
	}
	for _, pair := range pairs {
		left, right := aggregateTitleKey(pair[0]), aggregateTitleKey(pair[1])
		if titlesMatch(left, right) {
			t.Errorf("%q 与 %q 不应合并（%q vs %q）", pair[0], pair[1], left, right)
		}
	}
}

func TestJaroWinklerKnownValues(t *testing.T) {
	if got := jaroWinkler("MARTHA", "MARHTA"); got < 0.96 || got > 0.97 {
		t.Fatalf("MARTHA/MARHTA = %f，期望约 0.961", got)
	}
	if got := jaroWinkler("abc", "xyz"); got != 0 {
		t.Fatalf("abc/xyz = %f，期望 0", got)
	}
	if got := jaroWinkler("", ""); got != 1 {
		t.Fatalf("空串 = %f，期望 1", got)
	}
}

func TestTitleVoteAlgorithms(t *testing.T) {
	if got := bigramDice("总裁的替身新娘", "替身新娘总裁"); got < 0.6 {
		t.Errorf("词序重排 bigramDice=%f 应较高", got)
	}
	if got := lcsRatio("总裁夫人", "总裁夫人的秘密"); got <= 0 || got >= 1 {
		t.Errorf("lcsRatio=%f 应在 0~1 之间", got)
	}
	if bigramDice("", "总裁") != 0 || lcsRatio("总裁", "") != 0 {
		t.Error("空串相似度应为 0")
	}
}

func TestTitlesMatchReordered(t *testing.T) {
	// 单 Jaro-Winkler 对词序重排偏低（< 0.92 会漏判），三算法投票应补上这类盲区。
	pairs := [][2]string{
		{"我的总裁老公大人", "总裁老公大人我的"},
	}
	for _, pair := range pairs {
		left, right := aggregateTitleKey(pair[0]), aggregateTitleKey(pair[1])
		if jaroWinkler(left, right) >= titleMatchThreshold {
			t.Logf("%q / %q 单 Jaro-Winkler 已足够，该用例不体现投票价值", pair[0], pair[1])
			continue
		}
		if !titlesMatch(left, right) {
			t.Errorf("%q 与 %q 词序重排应判为同一部（votes=%d dice=%.3f lcs=%.3f jw=%.3f）",
				pair[0], pair[1], titleVoteCount(left, right),
				bigramDice(left, right), lcsRatio(left, right), jaroWinkler(left, right))
		}
	}
}

func TestIsGenericAggregateTitle(t *testing.T) {
	generic := []string{"1个月前", "3天前", "全集完结", "全部", "完结", "大结局", "预告", "热播", ""}
	for _, title := range generic {
		if !isGenericAggregateTitle(title) {
			t.Errorf("占位标题 %q 应被识别为噪声", title)
		}
	}
	real := []string{"总裁夫人", "重生之都市修仙", "闪婚总裁大人", "我的美女老板"}
	for _, title := range real {
		if isGenericAggregateTitle(title) {
			t.Errorf("真实剧名 %q 不应被当作噪声", title)
		}
	}
}
