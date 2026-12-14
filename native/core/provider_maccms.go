package core

import (
	"net/url"
	"regexp"
	"strings"
)

const (

// 0.8.25：两个动漫番剧站（用户要求接入，实测列表/详情/播放全通）。
//
// 与上面四个短剧站的关键差别：**它们是按集拆开的**（MK 动漫一部 12~24 集、
// 囧次元一部 12~19 集），而且清晰度普遍 720p~1080p —— 短剧站那种"整部剧
// 一个视频"的假设在这里不成立，所以 chapter 解析必须走通用路径。
)

var (
	maccmsNumericID = regexp.MustCompile(`^[0-9]{1,12}$`)

	// maccmsSaneEpisodeCeiling 是"角标上写的集数"能接受的上限。
	//
	// 短剧单集 60~120 秒，几百集已经是长剧；超过这个数基本都是角标文本
	// 跨卡片串了（实测出现过 `全110109集`）。宁可显示"集数未知"，也不能让
	// 详情页顶着「共 110109 集」这种明显荒唐的数字。
	maccmsSaneEpisodeCeiling = 999

	// 播放链接里的线路 / 集号（0.8.24）。两种模板各一条：
	//   /play/15269-2-70.html              → sid=2 nid=70
	//   /index.php/vod/play/id/50001/sid/1/nid/1.html → sid=1 nid=1
	maccmsPlayRouteDash  = regexp.MustCompile(`(?i)/play/[0-9]+-([0-9]+)-([0-9]+)\.html$`)
	maccmsPlayRouteNamed = regexp.MustCompile(`(?i)/vod/play/id/[0-9]+/sid/([0-9]+)/nid/([0-9]+)\.html$`)

	// 播放页里播放器配置的 JSON：`<script>var player_aaaa={...}</script>`。
	maccmsPlayerJSON  = regexp.MustCompile(`(?s)player_aaaa\s*=\s*(\{.*?\})\s*</script>`)
	maccmsPlayerField = regexp.MustCompile(`(?i)"url"\s*:\s*"([^"]+)"`)
	// 兜底：整页里裸的 m3u8/mp4 地址。花果的模板把地址拼在 iframe src 的 JS 串里，
	// 没有 player_aaaa，只能这样捞。
	maccmsMediaURL  = regexp.MustCompile(`(?i)(?:https?:)?//[^\s"'<>\\]+?\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?`)
	maccmsIframeTag = regexp.MustCompile(`(?is)<iframe\b[^>]*>`)
	maccmsTagAttr   = regexp.MustCompile(`(?is)([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*["']([^"']*)["']`)

	// 详情页标题清理：`短剧《X》全集免费高清在线观看_…`、`X_高清完整版在线观看_…`。
	maccmsTitleBracket = regexp.MustCompile(`《([^》]{1,80})》`)
	maccmsTitleScore   = regexp.MustCompile(`\s*[0-9]{1,2}\.[0-9]\s*$`)
)

var maccmsTitleSuffixes = []string{
	"全集免费高清在线观看", "高清完整版在线观看", "免费高清在线观看",
	"免费在线观看", "高清免费观看", "在线观看", "在线播放",
	"高清完整版", "完整版", "全集", "高清", "免费",
}

// maccmsProfile 描述一个苹果CMS 站点的**差异部分**。
type maccmsProfile struct {
	Source string
	Name   string
	Base   string
	// DetailPath 从详情页链接的 path 里认剧并取出剧集 ID。
	DetailPath *regexp.Regexp
	// PlayPath 从详情页里认「分集 / 播放」链接的 path。
	PlayPath *regexp.Regexp
	// DetailURL 按剧集 ID 拼详情页地址。
	DetailURL func(base, id string) string
	// ListURL 拼目录页（page 从 1 开始）。返回空串表示该站没有这一页。
	ListURL func(base string, page int) string
	// SearchURL 拼搜索页；nil 表示该站的搜索被 WAF 拦死（网果），只走本地缓存搜索。
	SearchURL func(base, query string, page int) string
}

var maccmsProfiles = map[string]maccmsProfile{}

func maccmsProfileFor(source string) (maccmsProfile, bool) {
	profile, found := maccmsProfiles[canonicalProviderSource(source)]
	return profile, found
}

// maccmsProfileForDynamic 先查运行时注入的自定义源，再回退到内置 profile。
// 这样苹果CMS 动态源能与内置源共用同一套解析逻辑，无需重新编译。
func (d *Downloader) maccmsProfileForDynamic(source string) (maccmsProfile, bool) {
	if isCustomSource(source) && d.customSources != nil {
		cfg, ok := d.customSources.get(source)
		if !ok || cfg.Type != "maccms" {
			return maccmsProfile{}, false
		}
		profile, err := cfg.maccmsProfile()
		if err != nil {
			return maccmsProfile{}, false
		}
		return profile, true
	}
	return maccmsProfileFor(source)
}

func maccmsMirrorHost(host string) bool {
	return maccmsSourceForHost(host) != ""
}

// maccmsSourceForHost 反查域名属于哪个苹果CMS 站源。
func maccmsSourceForHost(host string) string {
	host = strings.ToLower(strings.TrimSpace(host))
	if host == "" {
		return ""
	}
	for _, profile := range maccmsProfiles {
		parsed, err := url.Parse(profile.Base)
		if err == nil && strings.EqualFold(parsed.Hostname(), host) {
			return profile.Source
		}
	}
	return ""
}

// maccmsPath 取链接的 path 部分。站点的详情链接有相对也有绝对（伍果首页就是绝对地址），
// 统一先解析再匹配，避免把 `https://host/zywview/1.html` 判成非详情页。
func maccmsPath(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	parsed, err := url.Parse(raw)
	if err != nil {
		return ""
	}
	return parsed.Path
}

func maccmsDetailID(raw string, profile maccmsProfile) string {
	path := maccmsPath(raw)
	if path == "" || profile.DetailPath == nil {
		return ""
	}
	if matches := profile.DetailPath.FindStringSubmatch(path); len(matches) > 1 {
		return matches[1]
	}
	return ""
}

// maccmsRawAttr 从原始标签字符串里取属性（给 iframe 这类还没解析的片段用）。
func maccmsRawAttr(tag string, names ...string) string {
	for _, match := range maccmsTagAttr.FindAllStringSubmatch(tag, -1) {
		for _, name := range names {
			if strings.EqualFold(match[1], name) && strings.TrimSpace(match[2]) != "" {
				return strings.TrimSpace(match[2])
			}
		}
	}
	return ""
}

// ---------------------------------------------------------------- 目录 / 卡片
