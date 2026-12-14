package aggregate

import "testing"

// 合并用例表是活文档：遇到新的误合并就往 negatives 里加一条，
// 遇到新的漏合并就往 positives 里加一条。阈值不变的回归就靠这张表。
//
// 用例来源：各站源实际返回的标题写法（画质词、季数写法、繁体、副标题、
// 更新状态），以及「只差一个字但确实是另一部」的近似剧名。

var corpusBases = []string{
	"总裁夫人",
	"闪婚总裁大人",
	"我的美女老板",
	"重生之都市修仙",
	"离婚后总裁追妻",
	"替身甜妻",
	"医妃权倾天下",
	"穿越古代种田",
	"豪门千金归来",
	"隐婚老公太宠我",
}

var corpusSuffixes = []string{
	"",
	" 全集高清",
	"（2026）",
	" 国语",
	" HD",
	" 抢先",
	" 蓝光",
	" 1080p",
	" 更新至80集",
	" 完整版",
}

var corpusSeasons = []string{"第二季", "第2季", " 第2部"}

var corpusTraditionalPairs = [][2]string{
	{"总裁夫人", "總裁夫人"},
	{"爱在豪门", "愛在豪門"},
	{"梦境恋人", "夢境戀人"},
	{"结婚后恋爱", "結婚後戀愛"},
	{"娇妻驾到", "嬌妻駕到"},
	{"宝贝媳妇", "寶貝媳婦"},
	{"医院风云", "醫院風雲"},
	{"时间都知道", "時間都知道"},
	{"倾城之恋", "傾城之戀"},
	{"宠妻无度", "寵妻無度"},
}

var corpusSubtitlePairs = [][2]string{
	{"总裁夫人：家族的秘密", "总裁夫人"},
	{"闪婚总裁大人：先婚后爱", "闪婚总裁大人"},
	{"医妃权倾天下：宫墙内外", "医妃权倾天下"},
	{"替身甜妻：复仇计划", "替身甜妻"},
	{"重生之都市修仙：仙界篇", "重生之都市修仙"},
}

var corpusReorderPairs = [][2]string{
	{"我的总裁老公大人", "总裁老公大人我的"},
	{"闪婚之后爱上你", "爱上你闪婚之后"},
}

var corpusNearMiss = [][2]string{
	{"总裁夫人", "总裁的女儿"},
	{"重生之都市修仙", "重生之都市修神"},
	{"闪婚总裁大人", "闪婚总裁少爷"},
	{"我的美女老板", "我的帅气老板"},
	{"离婚后总裁追妻", "离婚后总裁娶妻"},
	{"替身甜妻", "替身娇妻"},
	{"医妃权倾天下", "医妃权倾后宫"},
	{"穿越古代种田", "穿越现代种田"},
	{"豪门千金归来", "豪门千金回乡"},
	{"隐婚老公太宠我", "隐婚老公太宠她"},
	{"总裁夫人", "总裁夫人秘史"},
	{"重生之都市修仙", "重生之都市修真"},
	{"闪婚总裁大人", "闪婚总裁千金"},
	{"我的美女老板", "我的美女上司"},
	{"替身甜妻", "替身甜女"},
	{"医妃权倾天下", "医妃权倾朝野"},
	{"穿越古代种田", "穿越古代经商"},
	{"豪门千金归来", "豪门少爷归来"},
	{"隐婚老公太宠我", "隐婚老婆太宠我"},
	{"离婚后总裁追妻", "离婚后总裁追子"},
}

var corpusNearMissSuffixes = []string{"", " 全集高清", "（2026）", " 国语", " HD"}

type corpusCase struct {
	left, right string
	same        bool
}

func buildCorpus() []corpusCase {
	cases := make([]corpusCase, 0, 256)
	for _, base := range corpusBases {
		for _, suffix := range corpusSuffixes {
			cases = append(cases, corpusCase{base, base + suffix, true})
		}
		for _, season := range corpusSeasons {
			cases = append(cases, corpusCase{base + season, base, true})
		}
	}
	for _, pair := range corpusTraditionalPairs {
		cases = append(cases, corpusCase{pair[0], pair[1], true})
	}
	for _, pair := range corpusSubtitlePairs {
		cases = append(cases, corpusCase{pair[0], pair[1], true})
	}
	for _, pair := range corpusReorderPairs {
		cases = append(cases, corpusCase{pair[0], pair[1], true})
	}
	for _, pair := range corpusNearMiss {
		for _, suffix := range corpusNearMissSuffixes {
			cases = append(cases, corpusCase{pair[0], pair[1] + suffix, false})
		}
	}
	return cases
}

func TestCorpusMeetsAcceptanceLine(t *testing.T) {
	cases := buildCorpus()
	if len(cases) < 200 {
		t.Fatalf("用例只有 %d 组，达不到验收要求", len(cases))
	}
	positives, negatives := 0, 0
	correct, missed, merged := 0, 0, 0
	for _, item := range cases {
		left, right := Key(item.left), Key(item.right)
		matched := Match(left, right)
		if item.same {
			positives++
			if matched {
				correct++
			} else {
				missed++
				t.Logf("漏合并：%q / %q（键 %q / %q）", item.left, item.right, left, right)
			}
			continue
		}
		negatives++
		if matched {
			merged++
			t.Logf("误合并：%q / %q（键 %q / %q）", item.left, item.right, left, right)
		} else {
			correct++
		}
	}
	accuracy := float64(correct) / float64(len(cases))
	missRate := float64(missed) / float64(positives)
	mergeRate := float64(merged) / float64(negatives)
	t.Logf("用例 %d 组（正 %d / 负 %d）：准确率 %.1f%%，漏合并 %.1f%%，误合并 %.1f%%",
		len(cases), positives, negatives, accuracy*100, missRate*100, mergeRate*100)
	if accuracy < 0.95 {
		t.Fatalf("准确率 %.1f%% 未达 95%% 验收线", accuracy*100)
	}
	if mergeRate > 0.02 {
		t.Fatalf("误合并 %.1f%% 超过 2%% 上限", mergeRate*100)
	}
	if missRate > 0.05 {
		t.Fatalf("漏合并 %.1f%% 超过 5%% 上限", missRate*100)
	}
}

func TestCorpusCoversBothDirections(t *testing.T) {
	cases := buildCorpus()
	same, diff := 0, 0
	for _, item := range cases {
		if item.same {
			same++
		} else {
			diff++
		}
	}
	if same < 100 || diff < 100 {
		t.Fatalf("正负例失衡：正 %d，负 %d", same, diff)
	}
}
