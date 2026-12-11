package aggregate

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

// 真实标题回归：语料来自 test/modules/*/fixtures/pages.json 里抓到的真实站点标题，
// 不是手写的规整剧名。合成语料验证的是「规则对不对」，这批验证的是「真实写法认不认」。

func loadRealTitles(t *testing.T) []string {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("testdata", "real_titles.json"))
	if err != nil {
		t.Fatalf("读不到真实标题语料：%v", err)
	}
	var titles []string
	if err := json.Unmarshal(raw, &titles); err != nil {
		t.Fatalf("真实标题语料不是合法 JSON：%v", err)
	}
	if len(titles) < 350 {
		t.Fatalf("真实标题只有 %d 条（下界 350），语料退化了", len(titles))
	}
	return titles
}

// 装饰后缀：真实站点会在标题后接画质/集数/年份/语言，这些必须能合并。
var realTitleDecorations = []string{
	"",
	" 全集",
	" 高清",
	" HD",
	" 1080p",
	" 国语",
	"（2026）",
	" 更新至80集",
	" 完整版",
}

// 近似但不同的剧名后缀：只差几个字，但确实是另一部，不能合并。
//
// 这里刻意不放「第二季 / 第2季」：项目设计把季数当同一部的不同包装
// （见 corpusSeasons 与 TestClusterMergesAcrossSources），剥掉季数后合并是预期行为。
var realTitleLookalikes = []string{
	"外传",
	"之逆袭",
	"大结局篇",
	"番外篇",
}

func TestRealTitlesMergeWithDecorations(t *testing.T) {
	titles := loadRealTitles(t)
	correct, total := 0, 0
	var misses []string
	for _, title := range titles {
		base := Key(title)
		for _, decoration := range realTitleDecorations {
			if decoration == "" {
				continue
			}
			total++
			if Match(base, Key(title+decoration)) {
				correct++
				continue
			}
			if len(misses) < 12 {
				misses = append(misses, title+" + "+decoration)
			}
		}
	}
	rate := float64(correct) / float64(total)
	t.Logf("真实标题加装饰后缀：%d 组，合并率 %.1f%%", total, rate*100)
	for _, miss := range misses {
		t.Logf("漏合并：%s", miss)
	}
	if rate < 0.90 {
		t.Fatalf("真实标题的装饰后缀合并率 %.1f%% 低于 90%%", rate*100)
	}
}

func TestRealTitlesKeepLookalikesApart(t *testing.T) {
	titles := loadRealTitles(t)
	merged, total := 0, 0
	var wrong []string
	for _, title := range titles {
		base := Key(title)
		for _, suffix := range realTitleLookalikes {
			total++
			if Match(base, Key(title+suffix)) {
				merged++
				if len(wrong) < 12 {
					wrong = append(wrong, title+" + "+suffix)
				}
			}
		}
	}
	rate := float64(merged) / float64(total)
	t.Logf("真实标题加近似剧名：%d 组，误合并率 %.1f%%", total, rate*100)
	for _, item := range wrong {
		t.Logf("误合并：%s", item)
	}
	if rate > 0.02 {
		t.Fatalf("真实标题的近似剧名误合并 %.1f%% 超过 2%%", rate*100)
	}
}

func TestRealTitlesKeepDistinctShowsApart(t *testing.T) {
	titles := loadRealTitles(t)
	checked, merged := 0, 0
	var wrong []string
	for i := 0; i+1 < len(titles); i += 2 {
		left, right := Key(titles[i]), Key(titles[i+1])
		// 键相同说明差异只在季数/画质/语言这类结构性噪声上，按设计本就该合并，
		// 不计入误合并——这条测试要抓的是「键不同却被判成同一部」。
		if left == right {
			continue
		}
		checked++
		if Match(left, right) {
			merged++
			if len(wrong) < 12 {
				wrong = append(wrong, titles[i]+" / "+titles[i+1])
			}
		}
	}
	rate := float64(merged) / float64(checked)
	t.Logf("真实标题两两配对：%d 组，误合并率 %.1f%%", checked, rate*100)
	for _, item := range wrong {
		t.Logf("误合并：%s", item)
	}
	if rate > 0.02 {
		t.Fatalf("真实标题两两配对误合并 %.1f%% 超过 2%%", rate*100)
	}
}

func TestRealTitlesSurviveNormalize(t *testing.T) {
	for _, title := range loadRealTitles(t) {
		key := Key(title)
		if key == "" {
			t.Fatalf("标题 %q 归一化后为空，会被当成通用标题", title)
		}
		if IsGeneric(key) {
			t.Fatalf("标题 %q 被误判为通用标题", title)
		}
		if Key(key) != key {
			t.Fatalf("标题 %q 的键不幂等", title)
		}
	}
}

func TestRealTitlesSeasonSuffixReportsRate(t *testing.T) {
	titles := loadRealTitles(t)
	withSeason, merged := 0, 0
	for _, title := range titles {
		if !containsAny(title, "第二季", "第二季", "第2季", "第3季", "第三季") {
			continue
		}
		withSeason++
		base := title
		for _, marker := range []string{"第二季", "第2季", "第三季", "第3季", "第二季"} {
			base = replaceAll(base, marker, "")
		}
		if Match(Key(title), Key(base)) {
			merged++
		}
	}
	t.Logf("带季数的真实标题 %d 条，去季数后能合并 %d 条", withSeason, merged)
}

func containsAny(text string, values ...string) bool {
	for _, value := range values {
		if len(value) > 0 && len(text) >= len(value) {
			for i := 0; i+len(value) <= len(text); i++ {
				if text[i:i+len(value)] == value {
					return true
				}
			}
		}
	}
	return false
}

func replaceAll(text, from, to string) string {
	if from == "" {
		return text
	}
	out := ""
	for {
		index := -1
		for i := 0; i+len(from) <= len(text); i++ {
			if text[i:i+len(from)] == from {
				index = i
				break
			}
		}
		if index < 0 {
			return out + text
		}
		out += text[:index] + to
		text = text[index+len(from):]
	}
}
