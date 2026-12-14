package core

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"regexp"
	"strings"
	"sync"
	"time"
)

// --- migrated from provider_huangguo_cards.go ---
var huangguoHTMLTag = regexp.MustCompile(`(?is)<(/?)([a-z][a-z0-9:-]*)\b(?:[^<>"']|"[^"]*"|'[^']*')*>`)

var huangguoNonContent = regexp.MustCompile(`(?is)<!--.*?-->|<script\b[^>]*>.*?</script\s*>|<style\b[^>]*>.*?</style\s*>`)

var huangguoTitleFragment = regexp.MustCompile(`(?i)(?:\b(?:class|type|title|aria-label)\s*=|(?:data|ata)-search-input|hg-search(?:__|-))`)

// --- migrated from provider_huangguo_portals.go ---
const ()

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
const ()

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
		Title        string      `json:"title"`
		Description  string      `json:"description"`
		Cover        string      `json:"cover"`
		EpisodeCount int         `json:"episode_count"`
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
