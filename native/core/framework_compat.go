package core

// framework_compat.go —— 干净版主程序的通用定义与兼容桩。
//
// 本文件只提供：通用常量、context key、数据结构表（空）、以及返回空结果的
// 兼容桩。所有具体站点的抓取/解析/解密实现已随 provider_*.go 一并删除；
// 站源数据只来自已安装 JS 模块或用户自定义苹果CMS源。
// 保留这些桩是为了让缓存/榜单/推荐/弹幕等框架的 IPC 契约继续可用，
// 它们不再产生任何网络请求，返回空数据。

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"regexp"
	"strings"
	"time"
)

// ---- 通用 context key ----
type providerTextUserAgentKey struct{}
type providerTextNoCacheKey struct{}

// ---- 通用常量 ----
var providerChinaTime = time.FixedZone("CST", 8*60*60)
var webProviderNumericID = regexp.MustCompile(`^[1-9][0-9]{0,17}$`)
var rankingSourceID = regexp.MustCompile(`^[a-zA-Z0-9_-]{1,100}$`)

const (
	legacyCloudFrontBaseURL = "https://d2pypzndaqisk.cloudfront.net"
	legacyFrontendURL       = "https://d2pypzndaqisk.cloudfront.net"
	sourceDuanju51          = "51duanju"
)

// ---- 空站点表（保留类型以兼容框架，内容为零）----
type providerBaseURLSpec struct {
	configured func(d *Downloader) string
	fallback   func(source string) string
}

var providerBaseURLTable = map[string]providerBaseURLSpec{}
var noMirrorFailover = map[string]bool{}
var builtinParseSources = map[string]bool{}
var legacyVipDropSources = map[string]bool{}
var sourceChapterTable = map[string]func(d *Downloader, ctx context.Context, source, sourceID string) (string, []Chapter, error){}
var coverAddressTable = map[string]func(d *Downloader, ctx context.Context, drama nativeDrama, source, id string) (string, error){}
var extraMetadataTable = map[string]func(engine *nativeEngine, ctx context.Context, drama nativeDrama, source, id string) (Drama, error){}
var shardAppSupplements = map[string]func(engine *nativeEngine) *hongguoCatalogState{}

// ---- 榜单框架（数据源为已安装模块；内置板为空）----
func findRankingBoard(id string) (rankingBoard, bool) {
	for _, board := range rankingBoards {
		if board.ID == id {
			return board, true
		}
	}
	return rankingBoard{}, false
}

func moduleRankingBoardSource(id string) (string, bool) {
	// 模块榜单板 ID 形如 <source>-<category>；这里只做源 id 的前缀匹配，
	// 具体是否存在交给 nativeSourceAvailable 判断。
	for _, module := range allLoadedModuleIDs() {
		if id == module || strings.HasPrefix(id, module+"-") {
			return module, true
		}
	}
	return "", false
}

// allLoadedModuleIDs 返回已加载模块 id（榜单兼容用）。
func allLoadedModuleIDs() []string {
	manifests := ModuleManifests()
	ids := make([]string, 0, len(manifests))
	for _, m := range manifests {
		ids = append(ids, m.ID)
	}
	return ids
}

func nativeRankingBoardSupported(board rankingBoard) bool {
	return moduleTakesOver(board.Source) && board.path != ""
}

func (engine *nativeEngine) cachedModuleRankingBoards(boards []rankingBoard) []rankingBoard {
	// 榜单板来自模块清单；内置板为空。这里保留已存在模块的分类榜单占位。
	out := append([]rankingBoard{}, boards...)
	for _, module := range allLoadedModuleIDs() {
		out = append(out, rankingBoard{
			ID: module + "-latest", Source: module, Name: "最近更新",
			Description: module + " 站点最近更新。", path: "latest",
		})
	}
	return out
}

// ---- 站点判断：只认模块/自定义源 ----
func moduleTakesOver(source string) bool {
	return moduleSource(source) != nil
}

// ---- 影子对比（内置实现已删除，恒为 module/none）----
func shadowModes() map[string]string {
	out := map[string]string{}
	for _, id := range allLoadedModuleIDs() {
		out[id] = "module"
	}
	return out
}

func setShadowMode(source, mode string) { /* 无内置实现可切换，忽略 */ }

// ---- 通用工具 ----
func providerSourceForURL(raw string) string {
	// 内置域名规则已删除；仅识别用户自定义源与该匹配的模块域名。
	if isCustomSource(raw) {
		return raw
	}
	return ""
}

func validLegacyToken(token string) bool { return strings.TrimSpace(token) != "" }

func hongguoHeat(row map[string]any) string      { return mapString(row, "heat", "hot") }
func hongguoOnlineDate(row map[string]any, now time.Time) string {
	return providerReleaseDate(mapString(row, "online_date", "onlineDate", "release_date"))
}

func (q hongguoRecommendationQuery) validate() error {
	if strings.TrimSpace(q.Genre) == "" {
		return errors.New("推荐分类无效")
	}
	return nil
}

func cloneHongguoCatalogState(state *hongguoCatalogState) *hongguoCatalogState {
	if state == nil {
		return nil
	}
	cloned := *state
	cloned.Feeds = make(map[string]hongguoCatalogCursor, len(state.Feeds))
	for name, cursor := range state.Feeds {
		cloned.Feeds[name] = cursor
	}
	return &cloned
}

// ---- 站点业务空桩：无网络、无解析，返回空数据 ----
func (d *Downloader) restoreHongguoCatalog(state *hongguoCatalogState) {}
func (d *Downloader) hongguoCatalogSnapshot() *hongguoCatalogState {
	return &hongguoCatalogState{Feeds: map[string]hongguoCatalogCursor{}}
}
func (d *Downloader) fetchHongguoRecommendations(ctx context.Context, query hongguoRecommendationQuery) (hongguoRecommendationPage, error) {
	return hongguoRecommendationPage{Dramas: []Drama{}}, nil
}
func (d *Downloader) hongguoSearchSuggestions(ctx context.Context, query string) ([]hongguoSearchSuggestion, error) {
	return []hongguoSearchSuggestion{}, nil
}
func (d *Downloader) crossSourceSearch(ctx context.Context, source, query string) ([]Drama, error) {
	return []Drama{}, nil
}
func (d *Downloader) loadRankingPage(ctx context.Context, board rankingBoard, page int, refresh bool) (rankingPage, error) {
	return rankingPage{BoardID: board.ID, Page: page, Items: []rankingItem{}}, nil
}

// ---- legacy 兼容桩（provider_legacy.go 已剥离为纯类型）----
func pkcs7Unpad(src []byte, blockSize int) ([]byte, error) {
	if len(src) == 0 || len(src)%blockSize != 0 {
		return nil, errors.New("invalid pkcs7 length")
	}
	pad := int(src[len(src)-1])
	if pad == 0 || pad > blockSize || pad > len(src) {
		return nil, errors.New("invalid pkcs7 padding")
	}
	for _, v := range src[len(src)-pad:] {
		if int(v) != pad {
			return nil, errors.New("invalid pkcs7 padding bytes")
		}
	}
	return src[:len(src)-pad], nil
}

func (d *Downloader) legacyCredentials() (legacyAccess, error) {
	return legacyAccess{}, errors.New("内置站点协议已移除")
}
func (d *Downloader) invalidateLegacyToken() {}
func (d *Downloader) apiEndpoint() string    { return "" }
func (d *Downloader) resetAPIEndpoint()      {}
func (a legacyAccess) userAgent() string     { return "" }

// ---- 保留decode辅助（供测试/兼容）----
var _ = json.Valid

// ---- app_categories 兼容：内置分类表为空 ----
type categoryValidator func(category string) bool
type categoryFetcher func(engine *nativeEngine, d *Downloader, ctx context.Context, source string, force bool) ([]nativeCategory, error)

var categoryValidators = map[string]categoryValidator{}
var categoryFetchers = map[string]categoryFetcher{}
var fixedCategorySets = map[string][]nativeCategory{}

// ---- legacyAPIError 实现 error ----
func (err *legacyAPIError) Error() string {
	if err == nil {
		return ""
	}
	return err.message
}

// ---- 详情元数据兼容桩（无站点解析）----
func huangguoDetailMetadata(body, pageURL, source, sourceID string) Drama {
	return Drama{}
}

// ---- 红果弹幕/客户端兼容桩（无网络）----
func (d *Downloader) hongguoClient() *hongguoAppClient {
	if d.hongguo == nil {
		d.hongguo = &hongguoAppClient{}
	}
	return d.hongguo
}
func (d *Downloader) hongguoAppRequest(ctx context.Context, method, path string, extra url.Values, payload any) (map[string]any, error) {
	return nil, errors.New("弹幕服务已随内置站源移除")
}
func hongguoPlaybackIDs(task Task) (string, string, bool) { return "", "", false }
func (d *Downloader) hongguoDanmaku(ctx context.Context, seriesID, videoID string, start, duration int64) (hongguoDanmakuPage, error) {
	return hongguoDanmakuPage{}, errors.New("弹幕服务已随内置站源移除")
}
func cloneDanmakuPage(page hongguoDanmakuPage) hongguoDanmakuPage { return page }
func parseHongguoDanmaku(result map[string]any, videoID string, start, duration int64) (hongguoDanmakuPage, error) {
	return hongguoDanmakuPage{}, nil
}

func pkcs7Pad(src []byte, blockSize int) []byte {
	pad := blockSize - len(src)%blockSize
	return append(src, bytes.Repeat([]byte{byte(pad)}, pad)...)
}

var sourceAliasTable = map[string]string{}
var sourceEmptyCatalogOK = map[string]bool{}

func chapterSourceKnown(source string) bool { return moduleSource(source) != nil || isCustomSource(source) }
func categorySourceKnown(source string) bool { return moduleSource(source) != nil || isCustomSource(source) }

func isHuangguoProviderSource(source string) bool {
	return isCustomSource(source) || moduleSource(canonicalProviderSource(source)) != nil
}
