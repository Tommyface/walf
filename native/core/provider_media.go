package core

import (
	"context"
	"fmt"
	"net/url"
	"strings"
	"time"
)

type providerMedia struct {
	credentials *providerMediaCredentials
	URL         string
	Referer     string
	Duration    time.Duration
	Playlist    string
	HLSKey      []byte
	CENCKey     []byte
	Quality     int
	Variants    []providerMedia
}

func (d *Downloader) providerBaseURL(source string) string {
	source = canonicalProviderSource(source)
	// 运行时注入的自定义源：base 取配置，不参与内置源的编译期 switch。
	if isCustomSource(source) && d.customSources != nil {
		if cfg, ok := d.customSources.get(source); ok {
			return strings.TrimRight(cfg.BaseURL, "/")
		}
	}
	var configured, fallback string
	if spec, ok := providerBaseURLTable[source]; ok {
		configured, fallback = spec.configured(d), spec.fallback(source)
	} else {
		fallback = legacyCloudFrontBaseURL
	}
	return strings.TrimRight(firstNonEmpty(configured, fallback), "/")
}

func (d *Downloader) providerURLCandidates(raw string) []string {
	source := providerSourceForURL(raw)
	if noMirrorFailover[source] {
		return []string{raw}
	}
	parsed, _ := url.Parse(raw)
	d.providerMu.Lock()
	preferred := d.providerHosts[source]
	d.providerMu.Unlock()
	var candidates []string
	seen := map[string]bool{}
	add := func(candidate string) {
		if candidate != "" && !seen[candidate] {
			seen[candidate] = true
			candidates = append(candidates, candidate)
		}
	}
	add(rehostProviderURL(parsed, preferred))
	configured := d.providerBaseURL(source)
	add(rehostProviderURL(parsed, configured))
	if providerSourceForURL(configured) == "" {
		return candidates
	}
	for _, candidate := range providerURLCandidates(raw) {
		add(candidate)
	}
	return candidates
}

func (d *Downloader) resolveProviderMedia(ctx context.Context, task Task) (providerMedia, error) {
	chapter := task.Chapter
	chapter.Source = canonicalProviderSource(chapter.Source)
	if chapter.Source == "" {
		chapter.Source = sourceFromDramaID(task.DramaID)
	}
	// 已安装的 JS 站源模块优先，内置实现作兜底。
	if moduleSource(chapter.Source) != nil {
		return d.moduleResolveMedia(ctx, chapter.Source, task)
	}
	media := providerMedia{URL: chapter.VideoURL, Referer: firstNonEmpty(chapter.Referer, d.providerBaseURL(chapter.Source)+"/")}
	// 以下为参考 zhenguojianTV v0.8.31 新增站源的按需播放解析：
	// 这些源详情里只存占位地址，播放时需再抓一次页面换新地址。
	if strings.HasPrefix(chapter.VideoURL, "maccms-play://") {
		if _, found := d.maccmsProfileForDynamic(chapter.Source); found {
			var err error
			media, err = d.resolveMaccmsPlayback(ctx, task)
			if err != nil {
				return providerMedia{}, err
			}
		}
	}
	if strings.HasPrefix(chapter.VideoURL, customAESPlayScheme) {
		var err error
		media, err = d.resolveCustomAESPlayback(ctx, task)
		if err != nil {
			return providerMedia{}, err
		}
	}
	if !isProviderHTTPMediaURL(media.URL) {
		return providerMedia{}, fmt.Errorf("%s 未返回有效播放地址，请刷新章节或确认站点访问权限", chapter.Source)
	}
	parsed, _ := url.Parse(media.URL)
	if strings.HasSuffix(strings.ToLower(parsed.Path), ".m3u8") || isListresPlaylist(media.URL) {
		playlist, finalURL, err := d.fetchMediaPlaylist(ctx, media.URL, media.Referer)
		if err != nil {
			return providerMedia{}, fmt.Errorf("获取播放列表失败: %w", err)
		}
		stats := inspectPlaylist(playlist)
		if !stats.ValidM3U8 {
			return providerMedia{}, fmt.Errorf("站点未返回有效 M3U8，可能需要登录或链接已失效")
		}
		if stats.Duration > 0 {
			media.Duration = stats.Duration
		}
		// 完整性提示：疑似预览/占位片段仅记录诊断，不拦截播放、不改变行为。
		if looksLikePreviewFragment(stats) {
			d.recordDiagnostic(diagnosticEvent{
				Event:   "playlist_preview_suspected",
				Source:  chapter.Source,
				Episode: task.Index + 1,
				Message: fmt.Sprintf("播放列表疑似试看/占位片段：%d 个分片，总时长 %s", stats.Segments, stats.Duration),
			})
		}
		media.Playlist = playlist
		media.URL = finalURL
	}
	return media, nil
}
