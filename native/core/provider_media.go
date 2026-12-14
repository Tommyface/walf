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
	// Asset 是模块声明的本地媒体相对路径（manifest.assets 白名单内）。
	// 非空时播放链路改走模块目录读盘，不发起任何网络请求。
	// assetPath 是校验后的磁盘绝对路径，由 resolveModuleAsset 填入；
	// 它不来自 JS，模块无法伪造。
	Asset     string
	assetPath string
	// assetRoot / assetManifest 只在模块内嵌媒体时非空，供播放列表里的
	// 相对分片引用按模块目录解析。两者都由宿主填入，模块无法指定。
	assetRoot     string
	assetManifest *moduleManifest
}

// isModuleAsset 判断这份媒体是否走模块内嵌资产路径。
func (media providerMedia) isModuleAsset() bool {
	return strings.TrimSpace(media.Asset) != ""
}

// hasLocalAsset 判断这份媒体是否已通过校验、可以直接读盘。
func (media providerMedia) hasLocalAsset() bool {
	return media.isModuleAsset() && media.assetPath != ""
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
	// 占位地址协议（苹果CMS、AES）由协议表决定怎么换真实地址。
	if _, err := d.resolvePlaceholderMedia(ctx, task, chapter.Source, &media); err != nil {
		return providerMedia{}, err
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
