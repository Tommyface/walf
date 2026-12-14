package core

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

// downloaderModuleHost 把 Downloader 的请求栈暴露给 JS 模块。
type downloaderModuleHost struct {
	d *Downloader
}

func (h downloaderModuleHost) Do(request *http.Request, timeout time.Duration) (*http.Response, error) {
	if host, ok := request.Context().Value(pinnedHostKey{}).(string); ok && host != "" {
		return h.d.doPinnedRequest(request, timeout, host)
	}
	// 模块站点域名解析不稳时会直接报 DNS 失败；这里允许请求在失败后
	// 由 CDN transport 用 DoH 重新解析并钉 IP 重试。
	return h.d.doCatalogRequestWithTimeout(withModuleResolveFallback(request), timeout)
}

// moduleRedirectMaxHops 是 host.resolveRedirects 最多跟随几跳。
//
// 短链一般 2~3 跳，10 跳已经能覆盖「短链 → 中间页 → 真实地址」的最长
// 正常链路。再多基本是循环重定向，跟下去只是白烧请求。
const moduleRedirectMaxHops = 10

// ResolveRedirects 跟随一次重定向，返回最终地址与整条链。
//
// 与 host.fetch 的区别：fetch 自己会跟随重定向，但模块拿不到中间地址，
// 而短链站源的签名往往要拿「跳转后的真实域名」来算。这里把链完整交出去。
//
// 整条链只占一个限流名额：从用户视角这是「一次请求」，按跳数重复计数会
// 让短链站源显得比同类源贵，进而被限速器不公平地排队。
func (h downloaderModuleHost) ResolveRedirects(ctx context.Context, raw string, maxHops int, timeout time.Duration, background bool) (jsRedirectResult, error) {
	target := strings.TrimSpace(raw)
	if !isProviderHTTPMediaURL(target) {
		return jsRedirectResult{}, errors.New("请求地址必须是 http/https")
	}
	if maxHops <= 0 {
		maxHops = 5
	}
	maxHops = min(maxHops, moduleRedirectMaxHops)
	if background {
		ctx = context.WithValue(ctx, backgroundCatalogKey{}, true)
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return jsRedirectResult{}, err
	}
	request.Header.Set("User-Agent", userAgent)
	release := func() {}
	if h.d != nil && h.d.limiter != nil {
		release, err = h.d.limiter.acquire(ctx, request)
		if err != nil {
			return jsRedirectResult{}, err
		}
	}
	defer release()
	if timeout > 0 {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, timeout)
		defer cancel()
		request = request.WithContext(ctx)
	}
	chain := []string{target}
	client := http.Client{Transport: http.DefaultTransport}
	if h.d != nil && h.d.client != nil {
		client = *h.d.client
	}
	client.Timeout = 0 // 交给上面的 ctx 控制，避免两层超时互相盖住
	client.CheckRedirect = func(next *http.Request, via []*http.Request) error {
		if next.URL.Scheme != "http" && next.URL.Scheme != "https" {
			return errors.New("重定向到非 http 地址")
		}
		chain = append(chain, next.URL.String())
		if len(via) >= maxHops {
			// 到上限就停：返回最后一跳的响应而不是报错，模块至少能拿到
			// 「跳到这里为止」的地址，比整个调用失败更有用。
			return http.ErrUseLastResponse
		}
		return nil
	}
	response, err := client.Do(request)
	if err != nil {
		return jsRedirectResult{}, err
	}
	defer response.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(response.Body, 64<<10))
	final := target
	if response.Request != nil && response.Request.URL != nil {
		final = response.Request.URL.String()
	}
	return jsRedirectResult{Final: final, Chain: chain, Status: response.StatusCode}, nil
}

// ReserveInfo 把限流器现状翻译成 host.reserve 的返回值。
func (h downloaderModuleHost) ReserveInfo(ctx context.Context, raw, lane string, background bool) jsReserveResult {
	if h.d == nil {
		return jsReserveResult{OK: true, Lane: lane}
	}
	return h.d.moduleReserveInfo(raw, lane, background)
}

// ModulePolicy 下发站点策略：模块据此决定翻几页、重试几次。
func (h downloaderModuleHost) ModulePolicy() (int, int) {
	defaults := defaultConfig()
	if h.d == nil {
		return moduleCallRetries, defaults.MaxPagesPerSort
	}
	retries := h.d.cfg.Retries
	if retries <= 0 {
		retries = moduleCallRetries
	}
	maxPages := h.d.cfg.MaxPagesPerSort
	if maxPages <= 0 {
		maxPages = defaults.MaxPagesPerSort
	}
	return retries, maxPages
}

// 模块化站源接入：canonicalProviderSource 识别模块 id 后，
// catalog / detail / resolve 走 JS 模块。

// isBuiltinModule 判断该 id 是否为内置站源（实现仍在 Go 侧）。
func isBuiltinModule(source string) bool {
	return isBundledSource(strings.ToLower(strings.TrimSpace(source)))
}

func (d *Downloader) moduleProvider(source string) *jsProvider {
	module := moduleSource(source)
	if module == nil {
		return nil
	}
	module.active.host = downloaderModuleHost{d: d}
	return module.active
}

func (d *Downloader) moduleCatalog(ctx context.Context, source string, page int, category, query string) ([]Drama, bool, error) {
	provider := d.moduleProvider(source)
	if provider == nil {
		return nil, false, errModuleMissing(source)
	}
	if query != "" {
		return provider.Search(ctx, page, query)
	}
	return provider.CatalogPage(ctx, page, category)
}

func (d *Downloader) moduleCategories(ctx context.Context, source string, force bool) ([]jsCategory, error) {
	provider := d.moduleProvider(source)
	if provider == nil {
		return nil, errModuleMissing(source)
	}
	return provider.Categories(ctx, force)
}

func (d *Downloader) moduleDetail(ctx context.Context, source, sourceID string) (Drama, []Chapter, error) {
	provider := d.moduleProvider(source)
	if provider == nil {
		return Drama{}, nil, errModuleMissing(source)
	}
	return provider.Detail(ctx, sourceID)
}

func (d *Downloader) moduleResolveMedia(ctx context.Context, source string, task Task) (providerMedia, error) {
	provider := d.moduleProvider(source)
	if provider == nil {
		return providerMedia{}, errModuleMissing(source)
	}
	media, err := provider.ResolveMedia(ctx, task)
	if err != nil {
		return providerMedia{}, err
	}
	return attachModuleAsset(provider.module, media)
}

// attachModuleAsset 把模块声明的 asset 相对路径校验成磁盘绝对路径。
//
// 校验失败不静默降级成网络地址——那会让「声明了本地资产却去联网」的模块
// 表现出与预期不符的行为。直接报错，模块作者能立刻看到原因。
func attachModuleAsset(module *jsModule, media providerMedia) (providerMedia, error) {
	if module == nil || !media.isModuleAsset() {
		return media, nil
	}
	manifest := module.manifest
	resolve := func(item providerMedia) (providerMedia, error) {
		if !item.isModuleAsset() {
			return item, nil
		}
		absolute, _, err := resolveModuleAsset(module.dir, item.Asset, manifest)
		if err != nil {
			return item, fmt.Errorf("模块 %s 的内嵌媒体不可用：%w", manifest.ID, err)
		}
		item.assetPath = absolute
		item.assetRoot = module.dir
		item.assetManifest = &manifest
		return item, nil
	}
	resolved, err := resolve(media)
	if err != nil {
		return providerMedia{}, err
	}
	media = resolved
	for index := range media.Variants {
		variant, err := resolve(media.Variants[index])
		if err != nil {
			return providerMedia{}, err
		}
		media.Variants[index] = variant
	}
	return media, nil
}

func errModuleMissing(source string) error {
	return &moduleMissingError{source: source}
}

type moduleMissingError struct{ source string }

func (e *moduleMissingError) Error() string {
	return "站源模块 " + e.source + " 未安装，请在 我的 › 模块 中安装后重试"
}
