package core

import (
	"encoding/json"
	"time"
)

// JS 站源模块：运行时加载，不参与编译期 switch。
// 契约：manifest.json 声明元信息，main.js 通过 module.exports 暴露函数。

const (
	// moduleAPIVersion 是当前应用支持的最高模块接口版本。
	//
	// api 2 的差别只在导出可以是 async：模块内部用 await 等待 host.fetch，
	// Go 侧在 goja eventloop 上驱动，同一模块的多次请求能真正并发。
	// api 1 的同步导出继续支持——已导入的模块不该因为应用升级而失效。
	moduleAPIVersion = 2
	// moduleAPIVersionMin 是仍然接受的最低接口版本。
	moduleAPIVersionMin  = 1
	moduleRuntimeJS      = "js"
	moduleRuntimeBuiltin = "builtin"
	moduleManifestFile   = "manifest.json"
	moduleEntryFile      = "main.js"
	moduleEntryBytes     = 4 << 20
	moduleVersionFile    = ".version"
	// moduleInstanceMax 是单个模块可同时存活的 goja 实例上限。积极性调用
	// 与后台任务会同时打同一个模块，实例太少会让后来者排队等空闲、把慢源
	// 的成功率拖成超时。从 4 提到 8：多出的实例按需创建，命中空闲池时不产生
	// goja 重建成本（program 已在 jsModule 中缓存，见 module_loader.go）。
	moduleInstanceMax = 8
	// moduleIdleTTL 是空闲实例的存活时长：超过就销毁，让出内存。
	//
	// 实例建好后常驻，单模块上限 8 个 × 50 个模块最坏 400 个 goja VM，
	// 每个都编译并驻留一份模块代码（上限 4MB）。实际同时被调用的远少于此，
	// 空闲太久的实例留着只是白占内存。取 90 秒：用户切页/切分类的间隔内
	// 复用仍然命中，超过就是真的冷了。
	moduleIdleTTL     = 90 * time.Second
	moduleCallRetries = 2
	// moduleGlobalVMBudget 是全应用同时存活的 goja 实例预算。
	//
	// 单模块上限 8 是个体约束，50 个模块最坏 400 个实例同时驻留——那不是
	// 「按需创建」该有的量级。全局预算给总量兜底：超预算时新实例先触发一次
	// 全局空闲驱逐，仍不够则照常创建（绝不阻塞调用，否则空闲实例占满预算
	// 会让后来者永久排队）。它是调度输入，不是硬闸门。
	moduleGlobalVMBudget = 64
	// moduleCallTimeout 是单次模块调用的硬上限。旧值 60s 与聚合 30s 叠加后，
	// 一个卡死的源要占满两轮才失败，整页被拖住。收到 8s：覆盖正常站点请求
	// （见 timeoutBC 用于更短的候选探测），慢源快速失败由上层降级处理。
	moduleCallTimeout = 8 * time.Second
	// timeoutBC 是候选线路/backfill 探测的短超时，比完整调用更激进：
	// 探测只需要判断"这个源此刻能不能用"，不需要等它把整页数据取完。
	timeoutBC       = 3 * time.Second
	moduleHTMLBytes = 8 << 20
)

// moduleManifest 是 manifest.json 的结构。
type moduleManifest struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Version     string `json:"version"`
	MinAPI      int    `json:"minApi"`
	MainSha256  string `json:"mainSha256"`
	Description string `json:"description"`
	Runtime     string `json:"runtime"`
	// API 是宿主择优后的生效槽位，不直接对应原始 JSON。
	API int `json:"-"`
	// APIs 是模块声明的额外槽位；api 字段本身也接受整数或数组，两者取并集。
	// 宿主在当前应用支持的范围内选最高值，为 api3 平滑升级留出共存窗口。
	APIs              []int    `json:"apis,omitempty"`
	Adult             *bool    `json:"adult"`
	Hosts             []string `json:"hosts"`
	Capabilities      []string `json:"capabilities"`
	AllowEmptyCatalog bool     `json:"allowEmptyCatalog"`
	// CoverHosts 声明该源的封面图床域名。列在这里的域名由宿主直接走
	// DoH 解析 + 钉 IP，省掉一次必然超时的直连；未列的仍先直连再回退。
	CoverHosts []string `json:"coverHosts,omitempty"`
	// CoverReferers 声明「封面域名 → Referer」的映射。原先这些是写死在
	// app_covers.go 里的站点特判（zdmhyg.cn / pic.tuafjz.cn / tideember.cc 等），
	// 属于站点知识而非宿主逻辑，下沉为 manifest 字段后由模块自述。
	// 未声明任何条目时，宿主回落到「用该源 base URL 的根路径作 Referer」。
	CoverReferers []moduleCoverReferer `json:"coverReferers,omitempty"`
	// ProtectedCdn 声明该源需要钉 IP 保护的 CDN 域名。原先写死在
	// network_dns_addresses.go 的 protectedCDNHost 里。
	ProtectedCdn []string `json:"protectedCdn,omitempty"`
	// LegacyCover 声明该源历史遗留封面的修复规则。原先写死在
	// provider_legacy_cover.go 里（硬编码 pic.zdmhyg.cn / zzzzznnn.lkkwip.cn），
	// 且只对 cloudfront 源生效。未声明则不做任何修复，封面地址原样使用。
	LegacyCover *moduleLegacyCover `json:"legacyCover,omitempty"`
	// CoverMirrors 声明封面图床的互备镜像：某个 host 被打掉时换另一个再试。
	// 原先写死在 app_covers.go 的 nativeCoverMirrorHosts 里（adjykj.com 三镜像）。
	CoverMirrors map[string][]string `json:"coverMirrors,omitempty"`
	// Assets 声明随模块分发的本地媒体文件（相对模块目录的路径）。
	// 只有列在这里的文件，resolveMedia 才能通过 asset 字段读取；
	// 未声明的路径一律拒绝。示例/离线模块靠它提供可播内容，不访问外部服务。
	Assets        []string `json:"assets,omitempty"`
	Retired       bool     `json:"retired,omitempty"`
	RetiredReason string   `json:"retiredReason,omitempty"`
}

// moduleCoverReferer 是单条封面 Referer 规则。
//
// Match 里的域名按「相等或为其子域」匹配（与 protectedCDNHost 同一语义）。
// Referer 为空时取该源 base URL 的根路径；非空时原样使用。
type moduleCoverReferer struct {
	Match   []string `json:"match"`
	Referer string   `json:"referer,omitempty"`
}

// moduleLegacyCover 是遗留封面的修复规则。
//
// 历史站源在库里存的是相对路径（如 `upload/xxx.jpg`），需要补成 CDN 绝对地址；
// 部分旧数据还带着已下线的 CDN 域名，需要先剥掉再按前缀重新拼接。
type moduleLegacyCover struct {
	// Base 是兜底 CDN 根地址，前缀都不命中时使用。
	Base string `json:"base"`
	// PrefixHosts 是「路径前缀 → CDN 根地址」映射，按前缀长度降序匹配，
	// 保证 `upload_01/` 优先于 `upload/`。
	PrefixHosts map[string]string `json:"prefixHosts,omitempty"`
	// StripHosts 里的域名视为已下线：命中时剥掉 scheme+host，
	// 把剩余路径交给前缀规则重新拼接。
	StripHosts []string `json:"stripHosts,omitempty"`
}

// moduleCapabilityNames 是 capabilities 的中文说明，供界面展示。
var moduleCapabilityNames = map[string]string{
	"search":          "搜索",
	"suggestions":     "搜索联想",
	"recommendations": "推荐",
	"danmaku":         "弹幕",
	"rankings":        "榜单",
	"cover":           "封面",
	"metadata":        "补充信息",
	"catalogState":    "目录状态",
	"vipMetadata":     "VIP 资料补齐",
}

// JS 侧结构：与 core 的 Drama/Chapter/providerMedia 对应。

type jsDramaPage struct {
	Items   []Drama `json:"items"`
	HasMore bool    `json:"hasMore"`
	Warning string  `json:"warning"`
}

type jsDetail struct {
	Drama    Drama     `json:"drama"`
	Chapters []Chapter `json:"chapters"`

	FlatID       string `json:"id"`
	FlatSource   string `json:"source"`
	FlatSourceID string `json:"sourceId"`
	FlatTitle    string `json:"title"`
	FlatDesc     string `json:"desc"`
	FlatCover    any    `json:"cover"`
}

type jsMedia struct {
	URL        string    `json:"url"`
	Referer    string    `json:"referer"`
	Playlist   string    `json:"playlist"`
	HLSKey     []byte    `json:"hlsKey"`
	CENCKey    []byte    `json:"cencKey"`
	Quality    int       `json:"quality"`
	DurationMS int64     `json:"durationMs"`
	Variants   []jsMedia `json:"variants"`
	// Asset 声明「随模块分发的本地媒体」，值是模块目录内的相对路径，
	// 必须在 manifest.assets 白名单里。宿主校验后直接读盘交给播放器，
	// 模块因此可以在不访问任何外部服务的前提下提供可播内容。
	// 留空表示走 URL/Playlist 的常规网络路径，行为与旧版一致。
	Asset string `json:"asset"`
}

func (m jsMedia) providerMedia() providerMedia {
	out := providerMedia{
		URL: m.URL, Referer: m.Referer, Playlist: m.Playlist,
		HLSKey: m.HLSKey, CENCKey: m.CENCKey, Quality: m.Quality, Asset: m.Asset,
	}
	if m.DurationMS > 0 {
		out.Duration = time.Duration(m.DurationMS) * time.Millisecond
	}
	for _, variant := range m.Variants {
		out.Variants = append(out.Variants, variant.providerMedia())
	}
	return out
}

type jsFetchRequest struct {
	Method          string            `json:"method"`
	URL             string            `json:"url"`
	Headers         map[string]string `json:"headers"`
	Body            string            `json:"body"`
	BodyBase64      string            `json:"bodyBase64"`
	TimeoutMS       int64             `json:"timeoutMs"`
	Limit           int64             `json:"limit"`
	FollowRedirects bool              `json:"followRedirects"`
	// ResolveIP 非空时，把连接目标改成该 IP，但 Host 头与 TLS SNI 仍用原域名。
	// 用于绕开本地 DNS 污染（域名解析到假 IP）。
	ResolveIP string `json:"resolveIP"`
	// CacheKey 非空时启用跨模块共享缓存；同一 key 的请求只发一次。
	CacheKey string `json:"cacheKey"`
	// CacheTTLSec 是缓存有效期（秒）；0 表示使用应用默认时长。
	CacheTTLSec int `json:"cacheTtlSec"`
	// Background 为真时这次请求走后台队列：让出前台带宽、只在前台空闲
	// 时才发。模块做定时刷新/预取这类「不急」的请求时用。
	Background bool `json:"background"`
}

type jsFetchResponse struct {
	Status     int                 `json:"status"`
	Headers    map[string][]string `json:"headers"`
	Body       string              `json:"body"`
	BodyBase64 string              `json:"bodyBase64"`
}

type jsCategory struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

var _ = json.Marshal
