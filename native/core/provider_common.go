package core

import (
	"context"
	"net"
	"sync"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"net/http"
	"net/url"

	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

const (
	sourceHuangguoAI    = "huangguoai"
	sourceHuangguoVideo = "huangguo-video"
	sourceHuangdou      = "huangdou"
	sourceHongguo       = "hongguo"
	sourceHuangju       = "huangju"
	sourceYeguo         = "yeguo"
	sourceDSD           = "dsd"
	sourceCloudFront    = "cloudfront"
	sourceSorani        = "sorani"
	sourceGuipian       = "guipian"
	sourceHanxiaoquan   = "hanxiaoquan"
	// 新增站源（参考 zhenguojianTV v0.8.31）：E站动漫、河马剧场。
	sourceEZDMW = "ezdmw"
	sourceHema  = "hema"
	// 橙果短剧：加密 JSON 接口站源。
	sourceChengguo = "chengguo"
	// 花魁短剧：Next.js 页面站源，入口域名 huakui1/2/3.com，剧集站在 huakui.net。
	sourceHuakui = "huakui"
	// 黄果主站：地址发布页 hgdhy11.com/way-home 指向 falpius.com（备用 whmxun.com）。
	// 黄果官网：falpius.com / whmxun.com，接口走 cloudfront + 加密响应。
	sourceHuangguoOfficial = "huangguo-official"
	sourceHuangguoMain     = "huangguo-main"
	sourceHuangguoSelected = "huangguo-selected"
	sourceHuangguoWelfare  = "huangguo-welfare"

	providerMaxBodyBytes = 20 * 1024 * 1024
	providerTimeout      = 12 * time.Second
)

var (
	// 镜像顺序参考 zhenguojianTV v0.8.31：主域实测超时时把仍存活的
	// thu.agdkczeyx.cc 提前，减少回退等待；其余镜像保留兜底。


	reTitleTag        = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	reH1Tag           = regexp.MustCompile(`(?is)<h1[^>]*>(.*?)</h1>`)
	reDescMeta        = regexp.MustCompile(`(?is)<meta\b[^>]*(?:name|property)=["'](?:description|og:description)["'][^>]*content=["']([^"']+)["'][^>]*>`)
	reEpisodeNumber   = regexp.MustCompile(`(?i)(?:第\s*0*(\d+)\s*(?:集|话|期)|(?:更新至|共|全)\s*0*(\d+)\s*(?:集|话|期)|(?:episode|ep)\s*#?\s*0*(\d+))`)
	reDateText        = regexp.MustCompile(`\d{4}-\d{1,2}-\d{1,2}`)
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



func (d *Downloader) fetchProviderText(ctx context.Context, rawURL, referer string) (string, error) {
	retries := d.cfg.Retries
	if retries <= 0 {
		retries = 3
	}
	if referer == "" {
		referer = rawURL
	}
	candidates := d.providerURLCandidates(rawURL)
	var lastErr error
	tried := 0
	for _, candidate := range candidates {
		if err := ctx.Err(); err != nil {
			return "", err
		}
		attempts := retries
		if len(candidates) > 1 {
			attempts = 1
		}
		for attempt := 1; attempt <= attempts; attempt++ {
			tried++
			if attempt > 1 {
				select {
				case <-time.After(time.Duration(attempt) * time.Second):
				case <-ctx.Done():
					return "", ctx.Err()
				}
			}
			timeout := providerTimeout
			if len(candidates) > 1 {
				timeout = 5 * time.Second
			}
			req, err := http.NewRequestWithContext(ctx, http.MethodGet, candidate, nil)
			if err != nil {
				return "", err
			}
			req.Header.Set("User-Agent", userAgent)
			if agent, ok := ctx.Value(providerTextUserAgentKey{}).(string); ok && agent != "" {
				req.Header.Set("User-Agent", agent)
			}
			if providerSourceForURL(rawURL) != "" {
				req.Header.Set("Referer", providerRefererForURL(candidate, referer))
			} else {
				req.Header.Set("Referer", referer)
			}
			req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
			if noCache, _ := ctx.Value(providerTextNoCacheKey{}).(bool); noCache {
				req.Header.Set("Cache-Control", "no-cache")
			}
			resp, err := d.doCatalogRequestWithTimeout(req, timeout)
			if err != nil {
				lastErr = err
				var backoff *requestBackoff
				if errors.As(err, &backoff) {
					break
				}
				continue
			}
			body, readErr := io.ReadAll(io.LimitReader(resp.Body, providerMaxBodyBytes+1))
			closeErr := resp.Body.Close()
			if readErr != nil {
				lastErr = readErr
				continue
			}
			if closeErr != nil {
				lastErr = closeErr
				continue
			}
			if len(body) > providerMaxBodyBytes {
				lastErr = fmt.Errorf("response exceeds %d bytes", providerMaxBodyBytes)
				continue
			}
			if resp.StatusCode < 200 || resp.StatusCode >= 300 || catalogResponseBlockReason(resp, body) != "" {
				lastErr = d.catalogResponseError(req, resp, body)
				if catalogResponseBlockReason(resp, body) != "" || resp.StatusCode >= 400 && resp.StatusCode < 500 && resp.StatusCode != 408 {
					break
				}
				continue
			}
			if source := providerSourceForURL(rawURL); source != "" {
				effectiveURL := req.URL
				if resp.Request != nil {
					effectiveURL = resp.Request.URL
				}
				d.providerMu.Lock()
				d.providerHosts[source] = effectiveURL.Scheme + "://" + effectiveURL.Host
				d.providerMu.Unlock()
			}
			rememberPlaybackResponseURL(ctx, rawURL, resp)
			return string(body), nil
		}
	}
	if len(candidates) > 1 && lastErr != nil {
		return "", fmt.Errorf("黄果来源请求失败：已尝试 %d 个域名，最后错误：%w", tried, lastErr)
	}
	return "", lastErr
}

func providerURLCandidates(rawURL string) []string {
	// 干净版主程序无内置镜像域名；原样返回，镜像由模块自行处理。
	return []string{rawURL}
}

func rehostProviderURL(u *url.URL, mirror string) string {
	mu, err := url.Parse(mirror)
	if err != nil || mu.Host == "" {
		return ""
	}
	copyURL := *u
	copyURL.Scheme = mu.Scheme
	copyURL.Host = mu.Host
	return copyURL.String()
}

func providerRefererForURL(candidate, fallback string) string {
	target, err := url.Parse(candidate)
	previous, previousErr := url.Parse(fallback)
	if err != nil || target.Host == "" || previousErr != nil || previous.Host == "" {
		return fallback
	}
	if source := providerSourceForURL(fallback); source != "" && (source == providerSourceForURL(candidate) || providerSourceForURL(candidate) == "") {
		previous.Scheme, previous.Host = target.Scheme, target.Host
	}
	previous.Fragment = ""
	return previous.String()
}

func sortProviderEpisodes(episodes []providerEpisode) {
	sort.SliceStable(episodes, func(i, j int) bool {
		if episodes[i].Index != episodes[j].Index {
			return episodes[i].Index < episodes[j].Index
		}
		return episodes[i].Key < episodes[j].Key
	})
}

func sortProviderChapters(chapters []Chapter) {
	sort.SliceStable(chapters, func(i, j int) bool {
		ei := chapterEpisodeNumber(chapters[i], i+1)
		ej := chapterEpisodeNumber(chapters[j], j+1)
		if ei != ej {
			return ei < ej
		}
		return chapters[i].ID < chapters[j].ID
	})
}

func chapterEpisodeNumber(ch Chapter, fallback int) int {
	if len(ch.CurrentEpisode) > 0 && string(ch.CurrentEpisode) != "null" {
		var n int
		if err := json.Unmarshal(ch.CurrentEpisode, &n); err == nil && n > 0 {
			return n
		}
		var s string
		if err := json.Unmarshal(ch.CurrentEpisode, &s); err == nil {
			return episodeIndex(s, fallback)
		}
	}
	return episodeIndex(ch.Title, fallback)
}

func rawEpisode(n int) json.RawMessage {
	if n <= 0 {
		n = 1
	}
	return json.RawMessage(strconv.Itoa(n))
}

func episodeIndex(s string, fallback int) int {
	if m := reEpisodeNumber.FindStringSubmatch(s); len(m) > 1 {
		for _, group := range m[1:] {
			if group == "" {
				continue
			}
			if n, err := strconv.Atoi(group); err == nil && n > 0 {
				return n
			}
		}
	}
	return fallback
}

func nextUnusedEpisodeIndex(preferred int, used map[int]bool) int {
	if preferred <= 0 {
		preferred = 1
	}
	if !used[preferred] {
		return preferred
	}
	for i := 1; ; i++ {
		if !used[i] {
			return i
		}
	}
}

func aiEpisodeKey(href, sourceID string) string {
	u, err := url.Parse(html.UnescapeString(href))
	path := href
	if err == nil {
		path = u.Path
	}
	path = strings.Trim(strings.TrimPrefix(path, "/video/"), "/")
	parts := strings.Split(path, "/")
	if len(parts) > 1 && parts[0] == sourceID {
		return cleanID(parts[len(parts)-1])
	}
	if len(parts) == 1 && parts[0] == sourceID {
		return ""
	}
	return cleanID(strings.Join(parts, "-"))
}

func detailIDFromString(s string) string {
	u, err := url.Parse(html.UnescapeString(s))
	path := s
	if err == nil {
		path = u.Path
	}
	parts := strings.Split(strings.Trim(path, "/"), "/")
	for i := 0; i+1 < len(parts); i++ {
		if parts[i] == "detail" {
			return cleanID(parts[i+1])
		}
	}
	return ""
}

func cleanID(s string) string {
	s = strings.TrimSpace(html.UnescapeString(s))
	s = strings.Trim(s, " /\t\r\n\"'")
	if q := strings.IndexAny(s, "?#"); q >= 0 {
		s = s[:q]
	}
	return s
}

func extractPageTitle(rawHTML string) string {
	if m := reH1Tag.FindStringSubmatch(rawHTML); len(m) > 1 {
		if t := cleanText(m[1]); t != "" {
			return t
		}
	}
	if m := regexp.MustCompile(`(?is)<meta\b[^>]*property=["']og:title["'][^>]*content=["']([^"']+)["'][^>]*>`).FindStringSubmatch(rawHTML); len(m) > 1 {
		if t := strings.TrimSpace(html.UnescapeString(m[1])); t != "" {
			return t
		}
	}
	if m := reTitleTag.FindStringSubmatch(rawHTML); len(m) > 1 {
		return cleanText(m[1])
	}
	return ""
}

func extractDescription(rawHTML string) string {
	if m := reDescMeta.FindStringSubmatch(rawHTML); len(m) > 1 {
		return strings.TrimSpace(html.UnescapeString(m[1]))
	}
	return ""
}

func extractAttr(block string, names ...string) string {
	for _, name := range names {
		re := regexp.MustCompile(`(?is)\b` + regexp.QuoteMeta(name) + `\s*=\s*["']([^"']+)["']`)
		if m := re.FindStringSubmatch(block); len(m) > 1 {
			return strings.TrimSpace(html.UnescapeString(m[1]))
		}
	}
	return ""
}

func extractByClassText(raw, className string) string {
	if className == "" {
		return ""
	}
	re := regexp.MustCompile(`(?is)<[^>]+class=["'][^"']*` + regexp.QuoteMeta(className) + `[^"']*["'][^>]*>(.*?)</[^>]+>`)
	if m := re.FindStringSubmatch(raw); len(m) > 1 {
		return cleanText(m[1])
	}
	return ""
}

func firstMatchText(re *regexp.Regexp, raw string) string {
	if m := re.FindString(raw); m != "" {
		return strings.TrimSpace(m)
	}
	return ""
}

func extractTags(raw string) []string {
	re := regexp.MustCompile(`(?is)<[^>]+class=["'][^"']*hg-tag[^"']*["'][^>]*>(.*?)</[^>]+>`)
	seen := map[string]bool{}
	var out []string
	for _, m := range re.FindAllStringSubmatch(raw, -1) {
		if len(m) < 2 {
			continue
		}
		v := cleanText(m[1])
		if v != "" && !seen[v] {
			seen[v] = true
			out = append(out, v)
		}
	}
	return out
}

func normalizeDate(s string) string {
	s = strings.TrimSpace(s)
	if s == "" {
		return ""
	}
	matches := reDateText.FindAllString(s, -1)
	for _, m := range matches {
		parts := strings.Split(m, "-")
		if len(parts) != 3 {
			continue
		}
		y, yErr := strconv.Atoi(parts[0])
		mo, moErr := strconv.Atoi(parts[1])
		d, dErr := strconv.Atoi(parts[2])
		if yErr == nil && moErr == nil && dErr == nil && y >= 2000 && y <= 2100 && mo >= 1 && mo <= 12 && d >= 1 && d <= 31 {
			return fmt.Sprintf("%04d-%02d-%02d", y, mo, d)
		}
	}
	return ""
}

func normalizeViews(s string) string {
	s = strings.TrimSpace(s)
	if s == "" {
		return ""
	}
	if strings.Contains(s, "次播放") {
		return s
	}
	if strings.ContainsAny(strings.ToLower(s), "w万") {
		return s + "次播放"
	}
	n, err := strconv.ParseFloat(s, 64)
	if err != nil || n <= 0 {
		return s
	}
	return strconv.FormatFloat(n, 'f', -1, 64) + "次播放"
}

func cleanText(s string) string {
	s = regexp.MustCompile(`(?is)<script\b.*?</script>`).ReplaceAllString(s, " ")
	s = regexp.MustCompile(`(?is)<style\b.*?</style>`).ReplaceAllString(s, " ")
	s = regexp.MustCompile(`(?is)<[^>]+>`).ReplaceAllString(s, " ")
	s = html.UnescapeString(s)
	s = spaceChars.ReplaceAllString(s, " ")
	return strings.TrimSpace(s)
}

func contextBlock(s string, start, end, padding int) string {
	if start < 0 {
		start = 0
	}
	if end < start {
		end = start
	}
	lo := start - padding
	if lo < 0 {
		lo = 0
	}
	hi := end + padding
	if hi > len(s) {
		hi = len(s)
	}
	return s[lo:hi]
}

func firstNonEmpty(values ...string) string {
	for _, v := range values {
		if strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}

func nonEmptyStrings(values ...string) []string {
	var out []string
	for _, v := range values {
		if strings.TrimSpace(v) != "" {
			out = append(out, strings.TrimSpace(v))
		}
	}
	return out
}

func mapString(m map[string]any, keys ...string) string {
	for _, key := range keys {
		if v, ok := m[key]; ok {
			switch x := v.(type) {
			case string:
				if text := strings.TrimSpace(x); text != "" {
					return text
				}
			case bool:
				return strconv.FormatBool(x)
			case float64:
				if x == float64(int64(x)) {
					return strconv.FormatInt(int64(x), 10)
				}
				return strconv.FormatFloat(x, 'f', -1, 64)
			case int:
				return strconv.Itoa(x)
			case json.Number:
				return x.String()
			}
		}
	}
	return ""
}

func mapStringSlice(m map[string]any, keys ...string) []string {
	seen := map[string]bool{}
	var out []string
	add := func(s string) {
		s = strings.TrimSpace(s)
		if s != "" && !seen[s] {
			seen[s] = true
			out = append(out, s)
		}
	}
	for _, key := range keys {
		v, ok := m[key]
		if !ok {
			continue
		}
		switch x := v.(type) {
		case string:
			for _, part := range strings.FieldsFunc(x, func(r rune) bool { return r == ',' || r == '/' || r == '，' || r == '、' }) {
				add(part)
			}
		case []any:
			for _, item := range x {
				if row, ok := item.(map[string]any); ok {
					// 上游 tags/categoryTags 可能是对象数组（如 [{name:"奇幻",custom:true}]），
					// 直接 fmt.Sprint 会打印成 "map[custom:true name:奇幻]" 这种 Go 内部格式。
					if name := mapString(row, "name", "title", "label", "tag"); name != "" {
						add(name)
					}
					continue
				}
				add(fmt.Sprint(item))
			}
		}
	}
	return out
}

func extractClosestAttr(raw string, start, end int, names ...string) string {
	if start < 0 {
		start = 0
	}
	if end < start {
		end = start
	}
	if end > len(raw) {
		end = len(raw)
	}
	for _, value := range []string{raw[start:end], contextBlock(raw, start, end, 600)} {
		if value == "" {
			continue
		}
		if attr := extractAttr(value, names...); attr != "" {
			return attr
		}
	}
	return ""
}

func titleNearDetail(raw, sourceID string) string {
	needle := "/detail/" + sourceID
	idx := strings.Index(raw, needle)
	if idx < 0 {
		return ""
	}
	return extractByClassText(contextBlock(raw, idx, idx+len(needle), 1800), "hg-drama-card__title")
}

func resolveProviderURL(baseURL, ref string) string {
	ref = strings.TrimSpace(html.UnescapeString(ref))
	if ref == "" {
		return ""
	}
	ref = strings.ReplaceAll(ref, `\/`, `/`)
	if strings.HasPrefix(ref, "//") {
		return "https:" + ref
	}
	u, err := url.Parse(ref)
	if err != nil {
		return ref
	}
	if u.IsAbs() {
		if u.Scheme == "http" {
			u.Scheme = "https"
		}
		return u.String()
	}
	base, err := url.Parse(baseURL)
	if err != nil {
		return ref
	}
	resolved := base.ResolveReference(u)
	if resolved.Scheme == "http" {
		resolved.Scheme = "https"
	}
	return resolved.String()
}

func isProviderHTTPMediaURL(raw string) bool {
	parsed, err := url.Parse(strings.TrimSpace(raw))
	return err == nil && (parsed.Scheme == "http" || parsed.Scheme == "https") && parsed.Hostname() != "" && parsed.User == nil
}

// --- migrated from provider_huangguo_cards.go ---
var huangguoHTMLTag = regexp.MustCompile(`(?is)<(/?)([a-z][a-z0-9:-]*)\b(?:[^<>"']|"[^"]*"|'[^']*')*>`)

var huangguoNonContent = regexp.MustCompile(`(?is)<!--.*?-->|<script\b[^>]*>.*?</script\s*>|<style\b[^>]*>.*?</style\s*>`)

var huangguoTitleFragment = regexp.MustCompile(`(?i)(?:\b(?:class|type|title|aria-label)\s*=|(?:data|ata)-search-input|hg-search(?:__|-))`)

// --- migrated from provider_huangguo_portals.go ---
const (
)

var (
	// 精选站首页每部剧是一个 <article class="card"> 块：封面在 card__cover 的
	// data-src 上（占位图在 src 上），标题在 card__title 的 <a> 里。整块扫描
	// 才能把封面和标题对上同一个剧标识。
	selectedCard      = regexp.MustCompile(`(?is)<article\b[^>]*class="[^"]*card[^"]*"[^>]*>(.*?)</article>`)
	selectedCardLink  = regexp.MustCompile(`(?i)href="/play/([a-zA-Z0-9_-]{2,64})/"`)
	selectedCardTitle = regexp.MustCompile(`(?is)<h3\b[^>]*class="[^"]*card__title[^"]*"[^>]*>\s*<a\b[^>]*>(.*?)</a>`)
	selectedEpisode   = regexp.MustCompile(`(?is)<a\b([^>]*class="[^"]*play-ep[^"]*"[^>]*)>(.*?)</a>`)
	welfareCard       = regexp.MustCompile(`(?is)<a\b([^>]*href="/detail/([a-zA-Z0-9_-]{2,64})/?"[^>]*)>\s*<img\b([^>]*)>`)
	// 懒加载封面：真图在 data-src / data-original 上，src 是占位图。
	cardCoverAttr  = regexp.MustCompile(`(?is)\b(?:data-src|data-original|data-lazy-src|src)=["']([^"']+)["']`)
	cardImgTag     = regexp.MustCompile(`(?is)<img\b[^>]*>`)
	cardCoverCSS   = regexp.MustCompile(`(?is)--cover:\s*url\(\s*['"]?([^'")]+)`)
	welfareEpisode = regexp.MustCompile(`(?is)<a\b([^>]*class="[^"]*detail-episode[^"]*"[^>]*)>(.*?)</a>`)
	portalAttr     = regexp.MustCompile(`(?is)([a-z-]+)="([^"]*)"`)
	portalTitle    = regexp.MustCompile(`(?is)<h1\b[^>]*>(.*?)</h1>`)
	portalPlayer   = regexp.MustCompile(`(?is)<div\b[^>]*data-play-player\b[^>]*>`)
	welfareMedia   = regexp.MustCompile(`(?is)<div\b[^>]*class="[^"]*dplayer-video[^"]*"[^>]*data-url="([^"]+)"`)
)

// portalCardCover 取卡片封面的真实地址。懒加载卡片的 src 是占位图，
// 真图在 data-src / data-original / data-lazy-src 上，个别卡片直接用 CSS 变量。
// --- migrated from provider_huangguo_web.go ---
const (
)

var (

	reHuangguoWebVideo     = regexp.MustCompile(`(?is)<a\b[^>]*href="(/videos/([a-z0-9]{4,60}))"[^>]*>(.*?)</a>`)
	reHuangguoWebTitle     = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	reHuangguoWebEpisodes  = regexp.MustCompile(`(?s)"episodes":(\[.*?\]),"firstChapterId"`)
	reHuangguoWebFree      = regexp.MustCompile(`(?s)"freeEpisodeCount":(\d{1,5})`)
	reHuangguoWebCoverHost = regexp.MustCompile(`https://([a-z0-9.\-]+)/cf[0-9]+/`)
	reHuangguoWebVideoSlug = regexp.MustCompile(`\\?"seoSlug\\?":\\?"([a-z0-9_-]{2,64})\\?"`)
	reHuangguoRscPush      = regexp.MustCompile(`(?s)self\.__next_f\.push\(\[1,("(?:[^"\\]|\\.)*")\]`)
	reHuangguoWebSeoSlug   = regexp.MustCompile(`\\?"seoSlug\\?":\\?"([a-z0-9_-]{2,64})\\?"`)
	reHuangguoWebCover     = regexp.MustCompile(`\\?"cover\\?":\\?"((?:https?:\\?/\\?/[^"\\]+|cf[0-9]+/[^"\\]+))\\?"`)
	reHuangguoWebName      = regexp.MustCompile(`\\?"title\\?":\\?"([^"\\]{1,200})\\?"`)
	reHuangguoWebCurrent   = regexp.MustCompile(`\\?"currentEpisode\\?":(\d{1,5})`)

	reHuangguoPublishEntry = regexp.MustCompile(`"name":"([^"]{2,20})"[^}]*?"path":"(https://[^"]+)"`)

	huangguoPublishMu       sync.Mutex
	huangguoPublishCached   map[string][]string
	huangguoPublishCachedAt time.Time
)

type huangguoWebEpisode struct {
	ChapterID string `json:"chapterId"`
	Episode   int    `json:"episode"`
	PlayTime  int    `json:"playTime"`
	Title     string `json:"title"`
	URL       string `json:"url"`
}

// huangguoPublishOrigins 从地址发布页解析各站点的可用入口。
//
// 发布页把入口按名称登记在 JSON 里（实测字段 name + path），例如
// 「黄果精选站」→ d2teten6pcf3ig.cloudfront.net、「黄果福利站」→ d24dalcptr65cw.cloudfront.net。
// 因此精选与福利也走发布页，域名变化时无需改代码。
// huangguoPortalOrigins 返回指定黄果站点的候选入口，发布页优先、内置兜底。
// huangguoWebJSONObjects 把页面里 RSC 载荷的 JSON 对象切开。
// 载荷用 \" 转义，直接按花括号配对扫描即可，不依赖字段顺序。
// huangguoWebCoverIndex 从首页载荷里取「剧标识 → 封面」。
// 封面是相对图床路径（cf230705/image/…），主机名取页面里出现的绝对封面域名。
// huangguoWebMediaURL 与主站前端一致：绝对地址原样使用，相对路径走同域
// /api/app/vid/h5/m3u8/ 代理（脚本 4606-*.js 的实现），不做跨主机拼接。
// --- migrated from provider_huangguo_worker.go ---
var huangguoWorkerBases = []string{
	"http://hghub-api.gyqingfengxulai.workers.dev",
	"https://hg1.tommyfac.ccwu.cc",
	"https://hg3.tommyfac.ccwu.cc",
	"https://api.tommyfac.ccwu.cc",
}

const huangguoWorkerBaseURL = "http://hghub-api.gyqingfengxulai.workers.dev"

// huangguoWorkerCandidates 返回候选入口：配置优先，其次内置多域名。
type huangguoWorkerPlayback struct {
	Status int `json:"status"`
	Data   struct {
		Streams struct {
			Main    string `json:"main"`
			Hevc    string `json:"hevc"`
			Preview string `json:"preview"`
		} `json:"streams"`
	} `json:"data"`
	Streams struct {
		Main    string `json:"main"`
		Hevc    string `json:"hevc"`
		Preview string `json:"preview"`
	} `json:"streams"`
}

// resolveHuangguoWorkerPlayback 通过 Worker 取某一集的播放地址。
// huangguoWorkerDo 发出请求：本地 DNS 对 workers.dev 被污染，
// 用 DoH 解析出的真实 IP 建连，Host 头与 TLS SNI 仍是原域名。
var huangguoWorkerClient = &http.Client{
	Timeout: 20 * time.Second,
	Transport: &http.Transport{
		MaxIdleConns:        32,
		MaxIdleConnsPerHost: 8,
		IdleConnTimeout:     90 * time.Second,
		DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
			host, port, splitErr := net.SplitHostPort(address)
			if splitErr != nil {
				return nil, splitErr
			}
			ips, lookupErr := resolveModuleDNS(ctx, host)
			if lookupErr != nil || len(ips) == 0 {
				return (&net.Dialer{Timeout: 8 * time.Second}).DialContext(ctx, network, address)
			}
			dialer := &net.Dialer{Timeout: 8 * time.Second}
			var lastErr error
			for _, ip := range ips {
				conn, dialErr := dialer.DialContext(ctx, network, net.JoinHostPort(ip, port))
				if dialErr == nil {
					return conn, nil
				}
				lastErr = dialErr
			}
			return nil, lastErr
		},
	},
}

// huangguoWorkerSequence 从章节取集数，取不到时回落到 1。
// ---- Worker 详情：官方 API 给出真实分集，比抓页面可靠 ----

type huangguoWorkerDetail struct {
	Data struct {
		ID           json.Number `json:"id"`
		Title        string `json:"title"`
		Description  string `json:"description"`
		Cover        string `json:"cover"`
		EpisodeCount int    `json:"episode_count"`
		Episodes     []struct {
			EpNum    int    `json:"ep_num"`
			Title    string `json:"title"`
			Duration int    `json:"duration"`
			Status   int    `json:"status"`
		} `json:"episodes"`
	} `json:"data"`
}

// fetchHuangguoWorkerDetail 通过 Worker 拿官方详情与分集。
// 页面抓取会把「相关推荐」误当分集（实测 21 集的剧解析出 44 条），
// 官方 API 只返回真实分集，所以优先用它。
// 51短剧镜像主机判定：媒体代理用它决定 Referer（源已迁移为 zip 模块，此处只保留主机表）。
var duanju51BaseMirrors = []string{
	"https://blue.xdrgcewe.cc",
}

func duanju51MirrorHost(host string) bool {
	host = strings.ToLower(strings.TrimSpace(host))
	if host == "" {
		return false
	}
	for _, origin := range duanju51BaseMirrors {
		if strings.TrimPrefix(strings.ToLower(origin), "https://") == host {
			return true
		}
	}
	return false
}

func normalizeProviderMediaURL(pageURL, raw string) string {
	raw = strings.TrimSpace(html.UnescapeString(raw))
	raw = strings.Trim(raw, " \t\r\n\"'")
	if raw == "" {
		return ""
	}
	if unquoted, err := strconv.Unquote("\"" + strings.ReplaceAll(raw, "\"", "\\\"") + "\""); err == nil {
		raw = unquoted
	}
	raw = strings.ReplaceAll(raw, `\/`, `/`)
	resolved := resolveProviderURL(pageURL, raw)
	if !strings.Contains(strings.ToLower(resolved), ".m3u8") && !strings.Contains(strings.ToLower(resolved), ".mp4") {
		return ""
	}
	return resolved
}
