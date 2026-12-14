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
	ID                string   `json:"id"`
	Name              string   `json:"name"`
	Version           string   `json:"version"`
	MinAPI            int      `json:"minApi"`
	MainSha256        string   `json:"mainSha256"`
	Description       string   `json:"description"`
	Runtime           string   `json:"runtime"`
	API               int      `json:"api"`
	Adult             *bool    `json:"adult"`
	Hosts             []string `json:"hosts"`
	Capabilities      []string `json:"capabilities"`
	AllowEmptyCatalog bool     `json:"allowEmptyCatalog"`
	// CoverHosts 声明该源的封面图床域名。列在这里的域名由宿主直接走
	// DoH 解析 + 钉 IP，省掉一次必然超时的直连；未列的仍先直连再回退。
	CoverHosts    []string `json:"coverHosts,omitempty"`
	Retired       bool     `json:"retired,omitempty"`
	RetiredReason string   `json:"retiredReason,omitempty"`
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
	Quality    int       `json:"quality"`
	DurationMS int64     `json:"durationMs"`
	Variants   []jsMedia `json:"variants"`
}

func (m jsMedia) providerMedia() providerMedia {
	out := providerMedia{
		URL: m.URL, Referer: m.Referer, Playlist: m.Playlist,
		HLSKey: m.HLSKey, Quality: m.Quality,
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
