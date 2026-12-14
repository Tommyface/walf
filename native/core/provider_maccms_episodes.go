package core

import (
	"golang.org/x/net/html"
	"strconv"
	"strings"
)

func maccmsEpisodes(body string, profile maccmsProfile, pageURL string) []providerEpisode {
	document := maccmsDocument(body)
	if document == nil {
		return nil
	}
	// 先收两拨：有确定集号的，和"全集 / 立即播放"这类没有集号的。
	//
	// 分成两拨是因为要**在有真实分集时丢掉无集号的那条**。旧逻辑把它们混在
	// 一起，无集号的走 `index = len+1` 兜底，恰好落在 1 号位，与紧随其后的
	// 「第01集」撞成同一个 Key —— 章节 ID 重复，第 1 集被"全集"顶掉。
	type pending struct {
		title string
		link  string
		index int
	}
	var numbered []pending
	var unnamed []pending
	seenLinks := map[string]bool{}
	seenNumbers := map[int]bool{}
	for _, anchor := range maccmsNodes(document, func(current *html.Node) bool { return maccmsTag(current, "a") }) {
		href := maccmsAttr(anchor, "href")
		path := maccmsPath(href)
		if path == "" || profile.PlayPath == nil || !profile.PlayPath.MatchString(path) {
			continue
		}
		link := resolveProviderURL(pageURL, href)
		if link == "" || seenLinks[link] {
			continue
		}
		title := strings.TrimSpace(firstNonEmpty(maccmsAttr(anchor, "title"), maccmsText(anchor)))
		if title == "" {
			continue
		}
		if strings.Contains(title, "APP") || strings.Contains(title, "下载") || strings.Contains(title, "客户端") {
			continue
		}
		seenLinks[link] = true
		number := maccmsEpisodeNumber(path, title)
		if number <= 0 {
			unnamed = append(unnamed, pending{title: title, link: link})
			continue
		}
		if seenNumbers[number] {
			continue
		}
		seenNumbers[number] = true
		numbered = append(numbered, pending{title: title, link: link, index: number})
	}
	// 有真实分集时，没有集号的那条一定是「全集 / 立即播放」这类整片入口 ——
	// 留着它既占号又和第一集撞 ID，直接丢掉。
	// 只有全站确实拿不到任何集号（伍果这种"整部一个视频"的站源）时才保留，
	// 否则会变成"这部剧一集都没有"。
	if len(numbered) > 0 {
		unnamed = nil
	}
	episodes := make([]providerEpisode, 0, len(numbered)+len(unnamed))
	for _, item := range numbered {
		episodes = append(episodes, providerEpisode{
			Key:   strconv.Itoa(item.index),
			Title: item.title,
			URL:   item.link,
			Index: item.index,
		})
	}
	for _, item := range unnamed {
		episodes = append(episodes, providerEpisode{
			Key:   strconv.Itoa(len(episodes) + 1),
			Title: item.title,
			URL:   item.link,
			Index: len(episodes) + 1,
		})
	}
	return episodes
}

// maccmsPlayRoute 拆出播放链接里的 sid / nid。
//
// 兼容两种模板：
//
//	网果 / 花果  /play/<id>-<sid>-<nid>.html、/zywplay/<id>-<sid>-<nid>.html
//	伍果 / 发果  /index.php/vod/play/id/<id>/sid/<sid>/nid/<nid>.html
//
// 拆不出来就返回 0，调用方退回用锚文本解析。
func maccmsPlayRoute(path string) (sid, nid int) {
	if m := maccmsPlayRouteDash.FindStringSubmatch(path); len(m) > 2 {
		sid, _ = strconv.Atoi(m[1])
		nid, _ = strconv.Atoi(m[2])
		return sid, nid
	}
	if m := maccmsPlayRouteNamed.FindStringSubmatch(path); len(m) > 2 {
		sid, _ = strconv.Atoi(m[1])
		nid, _ = strconv.Atoi(m[2])
		return sid, nid
	}
	return 0, 0
}

// maccmsEpisodeNumber 决定这一条播放链接算第几集。
//
// 顺序：先看链接里的 nid（权威），再用锚文本兜底。**链接里 sid=1 的单集
// 线路要特殊对待** —— 那是「全集 / 立即播放」，nid 恒为 1，如果直接当第 1 集
// 会把真正的第 1 集挤掉。判定方式：这一条是 sid=1 且锚文本里没有集号
// （「立即播放」「全集」这类），就交给调用方按"无集号"处理。
func maccmsEpisodeNumber(path, title string) int {
	sid, nid := maccmsPlayRoute(path)
	if nid > 0 {
		if sid == 1 && episodeIndex(title, 0) <= 0 {
			// 「全集 / 立即播放」：不是分集，别占号。
			return 0
		}
		return nid
	}
	return episodeIndex(title, 0)
}

// ---------------------------------------------------------------- 播放地址

// maccmsPlayerMedia 从播放页里捞媒体地址。
//
// 双路径（学的是苹果CMS 生态里的通用做法）：
//  1. `player_aaaa` 的 JSON `"url"` 字段 —— 网果 / 发果 / 伍果 都是这条；
//  2. 整页裸的 m3u8/mp4 地址 —— 花果的模板没有 player_aaaa，地址是 JS 拼在
//     iframe src 里的（`'/player/mui-player.php?'+ '标题' +',https://…/index.m3u8,'`）。
func maccmsPlayerMedia(body, pageURL string) string {
	if matches := maccmsPlayerJSON.FindStringSubmatch(body); len(matches) > 1 {
		if inner := maccmsPlayerField.FindStringSubmatch(matches[1]); len(inner) > 1 {
			if media := normalizeProviderMediaURL(pageURL, inner[1]); media != "" {
				return media
			}
		}
	}
	for _, tag := range maccmsIframeTag.FindAllString(body, -1) {
		for _, raw := range maccmsMediaURL.FindAllString(tag, -1) {
			if media := normalizeProviderMediaURL(pageURL, raw); media != "" {
				return media
			}
		}
	}
	for _, raw := range maccmsMediaURL.FindAllString(body, -1) {
		if media := normalizeProviderMediaURL(pageURL, raw); media != "" {
			return media
		}
	}
	return ""
}

// maccmsPlayerFrame 找"播放器外壳页"（iframe），用于再抓一层。
// 花果那类 JS 拼接的 src 已经在 maccmsPlayerMedia 里处理过，这里跳过。
func maccmsPlayerFrame(body, pageURL string) string {
	tag := maccmsIframeTag.FindString(body)
	if tag == "" {
		return ""
	}
	// 花果这类模板的 src 是 JS 拼接出来的（`'/player/x.php?'+ '标题' +',https://…m3u8,'`），
	// 属性值会被第一个单引号截断成半截地址，抓下去只会 404。
	if strings.Contains(tag, "'+") || strings.Contains(tag, `"+`) || strings.Contains(tag, "+'") {
		return ""
	}
	src := maccmsRawAttr(tag, "src", "data-src")
	if src == "" || strings.ContainsAny(src, "'\"") || strings.ContainsAny(src, " \t") {
		return ""
	}
	frame := resolveProviderURL(pageURL, src)
	if !isProviderHTTPMediaURL(frame) {
		return ""
	}
	return frame
}
