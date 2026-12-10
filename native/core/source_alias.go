package core

import "strings"

// sourceAliasTable 是「任意写法 → 稳定 id」的唯一别名表。
//
// 这张表取代了 canonicalProviderSource 里那个 24 分支 switch：
// 之前每加一个域名别名都要动分发函数，现在只加一行。
// 键必须是小写、去空白后的写法；值必须是 source 常量之一，
// 且键包含了 id 自身，因此 canonicalProviderSource 对同一输入是幂等的。
var sourceAliasTable = map[string]string{
	// 黄果系
	"huangguo":                      sourceHuangguoAI,
	"huangguoai":                    sourceHuangguoAI,
	"huangguoai.com":                sourceHuangguoAI,
	"huangguo-video":                sourceHuangguoVideo,
	"huangguo.video":                sourceHuangguoVideo,
	"huangguo-official":             sourceHuangguoOfficial,
	"黄果官网":                          sourceHuangguoOfficial,
	"officialwebsite":               sourceHuangguoOfficial,
	"dqsibjrdsxx5r.cloudfront.net":  sourceHuangguoOfficial,
	"huangguo-main":                 sourceHuangguoMain,
	"黄果主站":                          sourceHuangguoMain,
	"falpius.com":                   sourceHuangguoMain,
	"whmxun.com":                    sourceHuangguoMain,
	"huangguo-selected":             sourceHuangguoSelected,
	"黄果精选":                          sourceHuangguoSelected,
	"d2teten6pcf3ig.cloudfront.net": sourceHuangguoSelected,
	"huangguo-welfare":              sourceHuangguoWelfare,
	"黄果福利":                          sourceHuangguoWelfare,
	"d24dalcptr65cw.cloudfront.net": sourceHuangguoWelfare,

	// 黄豆（镜像域名随站点轮换，全部收在这里）
	"huangdou":      sourceHuangdou,
	"tideember.cc":  sourceHuangdou,
	"xqjurgek.top":  sourceHuangdou,
	"iwgsqufx.cc":   sourceHuangdou,
	"roufquunbu.cc": sourceHuangdou,
	"ahievheved.cc": sourceHuangdou,
	"momodrift.top": sourceHuangdou,
	"eyeonneb.cc":   sourceHuangdou,
	"lzlukvca.cc":   sourceHuangdou,
	"glowcanvas.cc": sourceHuangdou,
	"zuzuspot.top":  sourceHuangdou,
	"zuzucast.top":  sourceHuangdou,

	// 红果
	"hongguo":           sourceHongguo,
	"hongguoduanju.com": sourceHongguo,

	// 黄橘
	"huangju":         sourceHuangju,
	"huangju.net":     sourceHuangju,
	"api.huangju.net": sourceHuangju,

	// 野果（含分析域与发布页）
	"yeguo":               sourceYeguo,
	"ygdj7.com":           sourceYeguo,
	"www.ygdj7.com":       sourceYeguo,
	"analyze.buxefaex.cc": sourceYeguo,
	"delta.ygrwdsgt.cc":   sourceYeguo,
	"yeguodj.com":         sourceYeguo,
	"www.yeguodj.com":     sourceYeguo,

	// 大叔短剧
	"dsd":            sourceDSD,
	"dsd.com.se":     sourceDSD,
	"www.dsd.com.se": sourceDSD,

	"cloudfront": sourceCloudFront,

	// 含笑圈
	"hanxiaoquan":      sourceHanxiaoquan,
	"jennyhow.com":     sourceHanxiaoquan,
	"www.jennyhow.com": sourceHanxiaoquan,

	// 51 短剧
	"51duanju":         sourceDuanju51,
	"51短剧":             sourceDuanju51,
	"51dj":             sourceDuanju51,
	"blue.xdrgcewe.cc": sourceDuanju51,
	"51duanju.com":     sourceDuanju51,
	"www.51duanju.com": sourceDuanju51,
	"51duanju.app":     sourceDuanju51,

	// 河马剧场
	"hema":           sourceHema,
	"河马":             sourceHema,
	"河马剧场":           sourceHema,
	"河马短剧":           sourceHema,
	"www.kuaikaw.cn": sourceHema,
	"kuaikaw.cn":     sourceHema,

	// 以下源没有域名别名，登记自身保证幂等与「已知源」判定一致
	"sorani":   sourceSorani,
	"guipian":  sourceGuipian,
	"ezdmw":    sourceEZDMW,
	"chengguo": sourceChengguo,
	"huakui":   sourceHuakui,
}

// builtinParseSources 是仍在主程序里有内置解析链路的源，按迁移进度收缩。
// 模块上线一个就摘一个；摘空的当天本表删除，isHuangguoProviderSource 只剩
// 自定义源与 moduleSource 两个分支。
var builtinParseSources = map[string]bool{
	sourceHuangguoAI:    true,
	sourceHuangguoVideo: true,
	sourceYeguo:         true,
	sourceDSD:           true,
	sourceCloudFront:    true,
	sourceHuangguoMain:  true,
}

// sourceEmptyCatalogOK 是「首页为空不算错」的源。
//
// 这些站点的首页本来就可能没内容（发布页 / 门户位 / 福利位），
// 弹「站源暂未返回剧集」属于误报。之前写成五个 `source != X` 的连乘，
// 加一个源就要改一次判断，现在查表。
var sourceEmptyCatalogOK = map[string]bool{
	sourceYeguo:            true,
	sourceDSD:              true,
	sourceHuangguoMain:     true,
	sourceHuangguoSelected: true,
	sourceHuangguoWelfare:  true,
}

// canonicalSource 是别名表的唯一查询入口。空输入返回空串。
func canonicalSource(source string) string {
	key := strings.ToLower(strings.TrimSpace(source))
	if key == "" {
		return ""
	}
	if target, ok := sourceAliasTable[key]; ok {
		return target
	}
	return strings.TrimSpace(source)
}

// aliasTargets 返回别名表覆盖的全部稳定 id，供自检与清单比对。
func aliasTargets() []string {
	seen := map[string]bool{}
	for _, target := range sourceAliasTable {
		seen[target] = true
	}
	ids := make([]string, 0, len(seen))
	for id := range seen {
		ids = append(ids, id)
	}
	return ids
}

// aliasKeysFor 返回某个稳定 id 的全部写法，用于网络白名单与诊断展示。
func aliasKeysFor(id string) []string {
	keys := make([]string, 0, 4)
	for key, target := range sourceAliasTable {
		if target == id {
			keys = append(keys, key)
		}
	}
	return keys
}
