package core

import (
	"context"
	"fmt"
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
