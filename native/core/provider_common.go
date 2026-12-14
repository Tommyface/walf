package core

import (
	"fmt"
	"regexp"
	"strings"
	"time"
)

const (
	// 仍在运行路径上的源名。站点知识（封面 Referer / CDN 保护 / VIP 补齐 /
	// 遗留封面修复）已下沉为 manifest 字段，这三个常量不再被任何站点特判引用：
	//   - hongguo：hongguo_shared.go 的共享解析 + 推荐/目录缓存
	//   - huangguo-video：network_browser.go / network_media.go 的请求基址
	sourceHongguo       = "hongguo"
	sourceHuangguoVideo = "huangguo-video"

	providerMaxBodyBytes = 20 * 1024 * 1024
	providerTimeout      = 12 * time.Second
)

var (
	// 镜像顺序参考 zhenguojianTV v0.8.31：主域实测超时时把仍存活的
	// thu.agdkczeyx.cc 提前，减少回退等待；其余镜像保留兜底。

	reTitleTag      = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	reH1Tag         = regexp.MustCompile(`(?is)<h1[^>]*>(.*?)</h1>`)
	reDescMeta      = regexp.MustCompile(`(?is)<meta\b[^>]*(?:name|property)=["'](?:description|og:description)["'][^>]*content=["']([^"']+)["'][^>]*>`)
	reEpisodeNumber = regexp.MustCompile(`(?i)(?:第\s*0*(\d+)\s*(?:集|话|期)|(?:更新至|共|全)\s*0*(\d+)\s*(?:集|话|期)|(?:episode|ep)\s*#?\s*0*(\d+))`)
	reDateText      = regexp.MustCompile(`\d{4}-\d{1,2}-\d{1,2}`)
)

type providerEpisode struct {
	Key   string
	Title string
	URL   string
	Index int
	HLS   string
}

func providerDramaID(source, sourceID string) string {
	return source + ":" + strings.TrimSpace(sourceID)
}

func providerChapterID(source, sourceID, chapterKey string) string {
	return source + ":" + strings.TrimSpace(sourceID) + ":" + strings.TrimSpace(chapterKey)
}

func splitProviderDramaID(id string) (source, sourceID string, ok bool) {
	source, sourceID, ok = strings.Cut(strings.TrimSpace(id), ":")
	source = canonicalProviderSource(source)
	if !ok || strings.TrimSpace(sourceID) == "" {
		return "", "", false
	}
	// 内置源之外，已安装的 JS 模块源同样携带 source:id 形式的剧集标识。
	if !isHuangguoProviderSource(source) && moduleSource(source) == nil {
		return "", "", false
	}
	return source, strings.TrimSpace(sourceID), true
}

// isHuangguoProviderSource 判断某个源是否走内置解析链路。
//
// 只列**还没有 JS 模块**的源。已经有模块的源由 `moduleTakesOver` 放行，
// 留在这个名单里是冗余——两者都返回 true，但排查时看不出到底走了哪条路。
// 名单按「迁移进度」收缩，模块上线一个就摘一个；全部摘完时本函数只剩
// 自定义源与 moduleSource 两个分支。
func canonicalProviderSource(source string) string {
	normalized := strings.ToLower(strings.TrimSpace(source))
	if normalized == "" {
		return ""
	}
	// 已安装的 JS 站源模块优先：允许用模块替换内置实现，模块 id 与内置同名时以模块为准。
	if moduleSource(normalized) != nil {
		return normalized
	}
	return normalized
}

// canonicalSource 在零内置源版本中原样返回小写输入；兼容旧调用点。
func canonicalSource(source string) string {
	return strings.ToLower(strings.TrimSpace(source))
}

func mergeDramaMetadata(base, extra Drama) Drama {
	if base.VIP == nil && extra.VIP != nil {
		value := *extra.VIP
		base.VIP = &value
	}
	if extra.SortMetadata != nil && (base.SortMetadata == nil || extra.SortMetadata.CheckedAt.After(base.SortMetadata.CheckedAt)) {
		base.SortMetadata = extra.SortMetadata
	}
	if strings.TrimSpace(base.ID) == "" {
		base.ID = extra.ID
	}
	if strings.TrimSpace(base.Source) == "" {
		base.Source = extra.Source
	}
	if strings.TrimSpace(base.SourceID) == "" {
		base.SourceID = extra.SourceID
	}
	if strings.TrimSpace(base.Title) == "" {
		base.Title = extra.Title
	}
	if strings.TrimSpace(base.Name) == "" {
		base.Name = extra.Name
	}
	if strings.TrimSpace(base.Desc) == "" {
		base.Desc = extra.Desc
	}
	if strings.TrimSpace(base.Intro) == "" {
		base.Intro = extra.Intro
	}
	if coverPathFromAny(base.Cover) == "" {
		base.Cover = extra.Cover
	}
	if coverPathFromAny(base.CoverURL) == "" {
		base.CoverURL = extra.CoverURL
	}
	if valueEmpty(base.TotalEpisode) {
		base.TotalEpisode = extra.TotalEpisode
	}
	if valueEmpty(base.EpisodeCount) {
		base.EpisodeCount = extra.EpisodeCount
	}
	if strings.TrimSpace(base.ChannelName) == "" {
		base.ChannelName = extra.ChannelName
	}
	if strings.TrimSpace(base.CategoryName) == "" || (base.CategoryName == "首页" && extra.CategoryName != "") {
		base.CategoryName = extra.CategoryName
	}
	if strings.TrimSpace(base.Remark) == "" || base.Remark == "在线观看" {
		base.Remark = extra.Remark
	}
	if strings.TrimSpace(base.Score) == "" {
		base.Score = extra.Score
	}
	if strings.TrimSpace(base.Views) == "" {
		base.Views = extra.Views
	}
	if strings.TrimSpace(base.Heat) == "" {
		base.Heat = extra.Heat
	}
	if strings.TrimSpace(base.OnlineDate) == "" {
		base.OnlineDate = extra.OnlineDate
	}
	if len(base.Tags) == 0 {
		base.Tags = extra.Tags
	}
	if base.ReleaseStatus == "" || base.ReleaseStatus == "unknown" {
		base.ReleaseStatus = extra.ReleaseStatus
	}
	return base
}

func valueEmpty(v any) bool {
	if v == nil {
		return true
	}
	s := strings.TrimSpace(fmt.Sprint(v))
	return s == "" || s == "0" || s == "<nil>"
}
