package aggregate

import (
	"regexp"
	"strings"
	"sync"
	"unicode"
)

const MatchThreshold = 0.92

// BigramThreshold / LCSThreshold / VoteMin 构成三算法投票。
// bigram 对词序重排鲁棒，LCS 对增删中段鲁棒，Jaro-Winkler 对前缀相同鲁棒；
// 三者取两票，既补上单算法的盲区，又靠多数决压住误合并。
const (
	BigramThreshold = 0.80
	LCSThreshold    = 0.72
	VoteMin         = 2
)

// LengthRatioGuard 长度差超过该比例直接判不同，跳过相似度计算。
// 用于把聚类从 O(n²) 压到近似线性。
const LengthRatioGuard = 0.4

// 结构性噪声：季集、集数更新、分辨率、语言、格式后缀。
// 这些词在任何站点都表示「同一部剧的不同包装」，不构成区分。
var noisePatterns = []string{
	// 季集：第2季 / 第二季 / S02E03 / 第二部
	`第\s*[0-9一二三四五六七八九十百零]+\s*[季部]`,
	`(?i)season\s*[0-9]+`,
	`(?i)s[0-9]{1,2}e[0-9]{1,3}`,
	// 更新状态：更新至12集 / 全80集 / 共24集
	`(?i)(更新至|全集|共|已完结)\s*[0-9]+\s*[集话期]`,
	// 分辨率与编码
	`(?i)(4k|8k|1080p|720p|2160p|hdr|hevc|h264|h265)`,
	// 语言与字幕
	`(?i)(国语|粤语|英语|中字|中文字幕|简中|繁中|无字|双字)`,
	// 营销词
	`(完整版|未删减|全集|高清|超清|蓝光|抢先|独家|免费|热播|最新)`,
	// 年份：(2026) / 2026年
	`(?i)[（(]?\b(19|20)[0-9]{2}\b[)）]?年?`,
	// 清晰度与载体
	`(?i)(hd|bd|web-dl|webrip|bluray)`,
	// 站点把「剧名 / 短剧海报」当后缀拼在标题后，不是剧名的一部分
	`(剧名|短剧海报|海报|详情)$`,
}

// 标题末尾的副标题分隔符：只保留主标题参与比较。
var subtitleSeparators = []string{"：", ":", "——", " - ", "｜", "|"}

// 繁简对照表：影视标题里高频的繁体字，每对键只出现一次。
var chineseDigit = map[rune]string{
	'零': "0", '一': "1", '二': "2", '三': "3", '四': "4",
	'五': "5", '六': "6", '七': "7", '八': "8", '九': "9", '十': "10",
}

// StripNoise 剥掉结构性噪声，得到「主标题」。
//
// 副标题不在这里截断：截断会把「精灵宝可梦：时拉比…」和「精灵宝可梦：梦幻…」
// 压成同一个键「精灵宝可梦」，两部不同的剧场版被并成一张卡。
// 分隔符统一成「：」保留在键里，让 Match 用「短键 + 分隔符」判定这是同一部的副标题写法。
func StripNoise(title string) string {
	out := strings.TrimSpace(title)
	if out == "" {
		return ""
	}
	for _, separator := range subtitleSeparators {
		out = strings.ReplaceAll(out, separator, subtitleMarker)
	}
	for pass := 0; pass < 2; pass++ {
		for _, pattern := range compiledNoise() {
			out = pattern.ReplaceAllString(out, "")
		}
	}
	return strings.TrimSpace(out)
}

// subtitleMarker 是副标题分隔符在键里的统一形态，同时充当「此处是副标题」的标记。
// Normalize 会丢弃所有非字母数字字符，唯独保留它——否则「A：B」和「A」的键
// 都会变成「ab」「a」，副标题判定就失效了。
const subtitleMarker = "："

const subtitleMarkerRune = '：'

// Normalize 做繁简、数字与字符集归一化。
func Normalize(title string) string {
	var builder strings.Builder
	for _, r := range title {
		if simplified, ok := traditionalToSimplified[r]; ok {
			r = simplified
		}
		if mapped, ok := chineseDigit[r]; ok {
			builder.WriteString(mapped)
			continue
		}
		switch {
		case r >= 0xFF01 && r <= 0xFF5E:
			r -= 0xFEE0
		}
		r = unicode.ToLower(r)
		// 全角「：」在前一步已折成半角「:」，这里两种形态都要认。
		if r == subtitleMarkerRune || r == ':' {
			builder.WriteRune(subtitleMarkerRune)
			continue
		}
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			builder.WriteRune(r)
		}
	}
	return builder.String()
}

// genericPattern 匹配不是剧名的占位标题：时间标记、状态词、纯数字等。
// 这类文本被多源共用，若参与同名合并会把无关条目聚成一张卡。
var genericPattern = regexp.MustCompile(`^(?:[0-9]+(?:个月|天|小时|分钟|年|月|周)[前后]?|第?[0-9]+[集话期]|全部|所有|完结|全集|大结局|预告|花絮|正在更新|暂无标题|未知|默认|更多|其他|热播|推荐|精选|_count\b.*)$`)

// IsGeneric 判断标题是否是不能作为聚合键的占位文本。
func IsGeneric(title string) bool {
	key := Key(title)
	if key == "" || len([]rune(key)) < 2 {
		return true
	}
	return genericPattern.MatchString(key) || genericPattern.MatchString(strings.TrimSpace(title))
}

// Key 是一段式入口：剥离 + 归一化，供分桶使用。
func Key(title string) string {
	return Normalize(StripNoise(title))
}

// Match 判断两个已归一化的标题是否指同一部剧。
func Match(left, right string) bool {
	if left == "" || right == "" {
		return false
	}
	if left == right {
		return true
	}
	// 一字之差常是另一部（修仙/修神、前篇/后篇、ZEZTZ/ZZZ）。
	// 等长且只差一个 rune 时直接否决，不设长度上限：真实语料里
	// 「IDOLiSH7…剧场总集篇前篇 / 后篇」有 14 个字，被长度上限放过而误合并。
	if len([]rune(left)) == len([]rune(right)) {
		diff := 0
		ar, br := []rune(left), []rune(right)
		for i := range ar {
			if ar[i] != br[i] {
				diff++
				if diff > 1 {
					break
				}
			}
		}
		if diff == 1 {
			return false
		}
	}
	// 副标题变体：长键恰好是「短键 + 副标题标记 + 内容」时判为同一部。
	// 这一步必须排在长度守卫之前——副标题会让长度差超过 0.4 的阈值，
	// 而这类差异是同一部剧的包装差别，不是另一部作品。
	if strings.HasPrefix(left, right+subtitleMarker) || strings.HasPrefix(right, left+subtitleMarker) {
		return true
	}
	// 长度差过大直接否决，避免「短标题被长标题包含」时的误合并。
	short, long := left, right
	if len(short) > len(long) {
		short, long = long, short
	}
	if long == "" || float64(len(long)-len(short))/float64(len(long)) > LengthRatioGuard {
		return false
	}
	// 前缀追加守卫：一个键是另一个的真前缀时判为不同作品。
	// 同一部剧的写法差异（季数、画质、字幕）在 StripNoise / Normalize 阶段就抹平了；
	// 走到这里还多出一截内容的，通常是「秘史」「外传」这类另一部。
	//
	// 唯一例外是副标题：长键以「短键 + 副标题分隔符」开头时，
	// 「总裁夫人：家族的秘密」和「总裁夫人」按设计是同一部。
	if strings.HasPrefix(long, short) {
		return false
	}
	return Vote(left, right) >= VoteMin
}

// Vote 返回三个相似度算法中达到各自阈值的票数。
// Match 的守卫已先行排除长度悬殊与一字之差，这里只做多数决。
func Vote(left, right string) int {
	votes := 0
	if JaroWinkler(left, right) >= MatchThreshold {
		votes++
	}
	if BigramDice(left, right) >= BigramThreshold {
		votes++
	}
	if LCSRatio(left, right) >= LCSThreshold {
		votes++
	}
	return votes
}

// BigramDice 用相邻二元组交集的 Dice 系数衡量相似度（0~1）。
// 对词序重排鲁棒：顺序换了但二元组集合基本不变。中文按 rune 比较。
func BigramDice(left, right string) float64 {
	a, b := []rune(strings.ReplaceAll(left, " ", "")), []rune(strings.ReplaceAll(right, " ", ""))
	if len(a) == 0 || len(b) == 0 {
		return 0
	}
	if string(a) == string(b) {
		return 1
	}
	if len(a) < 2 || len(b) < 2 {
		return 0
	}
	counts := make(map[string]int, len(a)-1)
	for i := 0; i+1 < len(a); i++ {
		counts[string(a[i:i+2])]++
	}
	intersection := 0
	for i := 0; i+1 < len(b); i++ {
		gram := string(b[i : i+2])
		if counts[gram] > 0 {
			counts[gram]--
			intersection++
		}
	}
	return float64(2*intersection) / float64(len(a)+len(b)-2)
}

// LCSRatio 用最长公共子序列占两串平均长度的比例衡量相似度（0~1）。
// 对中段增删鲁棒。长度上限由 Match 的长度比守卫约束，这里无需额外裁剪。
func LCSRatio(left, right string) float64 {
	a, b := []rune(left), []rune(right)
	if len(a) == 0 || len(b) == 0 {
		return 0
	}
	previous := make([]int, len(b)+1)
	current := make([]int, len(b)+1)
	for i := 1; i <= len(a); i++ {
		for j := 1; j <= len(b); j++ {
			if a[i-1] == b[j-1] {
				current[j] = previous[j-1] + 1
			} else if previous[j] >= current[j-1] {
				current[j] = previous[j]
			} else {
				current[j] = current[j-1]
			}
		}
		previous, current = current, previous
	}
	return float64(2*previous[len(b)]) / float64(len(a)+len(b))
}

// JaroWinkler 计算两个字符串的 Jaro-Winkler 相似度（0~1）。
// 实现参照 RapidFuzz 的定义；中文按 rune 比较。
func JaroWinkler(left, right string) float64 {
	a, b := []rune(left), []rune(right)
	if len(a) == 0 && len(b) == 0 {
		return 1
	}
	if len(a) == 0 || len(b) == 0 {
		return 0
	}
	similarity := jaro(a, b)
	if similarity < 0.7 {
		return similarity
	}
	prefix := 0
	for prefix < len(a) && prefix < len(b) && prefix < 4 && a[prefix] == b[prefix] {
		prefix++
	}
	return similarity + float64(prefix)*0.1*(1-similarity)
}

// jaro 是 Jaro 相似度的基础实现。
func jaro(a, b []rune) float64 {
	if len(a) == 0 && len(b) == 0 {
		return 1
	}
	if len(a) == 0 || len(b) == 0 {
		return 0
	}
	matchDistance := max(len(a), len(b))/2 - 1
	if matchDistance < 0 {
		matchDistance = 0
	}
	aMatches := make([]bool, len(a))
	bMatches := make([]bool, len(b))
	matches := 0
	for i := range a {
		start := i - matchDistance
		if start < 0 {
			start = 0
		}
		end := i + matchDistance + 1
		if end > len(b) {
			end = len(b)
		}
		for j := start; j < end; j++ {
			if bMatches[j] || a[i] != b[j] {
				continue
			}
			aMatches[i] = true
			bMatches[j] = true
			matches++
			break
		}
	}
	if matches == 0 {
		return 0
	}
	transpositions := 0
	k := 0
	for i := range a {
		if !aMatches[i] {
			continue
		}
		for !bMatches[k] {
			k++
		}
		if a[i] != b[k] {
			transpositions++
		}
		k++
	}
	m := float64(matches)
	return (m/float64(len(a)) + m/float64(len(b)) + (m-float64(transpositions)/2)/m) / 3
}

// 编译好的噪声正则缓存：StripNoise 会被聚合循环反复调用，
// 每次都 regexp.MustCompile 会成为热点。
var (
	titleNoiseOnce     sync.Once
	titleNoiseCompiled []*regexp.Regexp
)

func compiledNoise() []*regexp.Regexp {
	titleNoiseOnce.Do(func() {
		titleNoiseCompiled = make([]*regexp.Regexp, 0, len(noisePatterns))
		for _, pattern := range noisePatterns {
			titleNoiseCompiled = append(titleNoiseCompiled, regexp.MustCompile(pattern))
		}
	})
	return titleNoiseCompiled
}

func mustCompile(pattern string) *regexp.Regexp { return regexp.MustCompile(pattern) }
