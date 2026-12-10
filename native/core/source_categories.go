package core

import (
	"context"
	"strconv"
	"strings"
)

// categoryValidator 判断某个分类 id 对该源是否合法。
type categoryValidator func(category string) bool

// categoryValidators 取代 validNativeCategory 里的按源 switch。
var categoryValidators = map[string]categoryValidator{
	sourceHuangguoAI: func(category string) bool {
		for _, entry := range nativeAICategories {
			if category == entry.ID {
				return true
			}
		}
		return false
	},
	sourceHuangguoVideo: func(category string) bool {
		id, err := strconv.Atoi(category)
		return err == nil && id > 0
	},
	sourceCloudFront: func(category string) bool {
		return strings.TrimSpace(category) == category
	},
	sourceYeguo: func(category string) bool {
		return validYeguoCategory(category)
	},
	sourceDSD: func(category string) bool {
		return webProviderNumericID.MatchString(category)
	},
	sourceHuangguoMain:     onlyEmptyCategory,
	sourceHuangguoSelected: onlyEmptyCategory,
	sourceHuangguoWelfare:  onlyEmptyCategory,
}

func onlyEmptyCategory(category string) bool { return category == "" }

// fixedCategorySets 是不需要联网、分类表写死的源。
// 表项存在但为空表示该源只有「全部」一项，这是合法状态，不是缺实现。
var fixedCategorySets = map[string][]nativeCategory{
	sourceHuangguoAI: nativeAICategories,
	sourceHuangdou:   {},
}

// categoryFetcher 抓取某个源的分类列表（不含「全部」）。
type categoryFetcher func(engine *nativeEngine, d *Downloader, ctx context.Context, source string, force bool) ([]nativeCategory, error)

// categoryFetchers 取代 nativeCategories 里的按源 switch。
var categoryFetchers = map[string]categoryFetcher{
	sourceCloudFront: func(_ *nativeEngine, d *Downloader, ctx context.Context, source string, _ bool) ([]nativeCategory, error) {
		var tabs legacyTabList
		if err := d.fetchAPI(ctx, "/api/app/playlet-tab/all", nil, &tabs); err != nil {
			return nil, err
		}
		var categories []nativeCategory
		for _, tab := range tabs {
			if validNativeCategory(source, tab.ID) && tab.ID != "" && tab.Name != "" {
				categories = append(categories, nativeCategory{ID: tab.ID, Name: tab.Name})
			}
		}
		return categories, nil
	},
	sourceHuangguoVideo: func(_ *nativeEngine, d *Downloader, ctx context.Context, source string, _ bool) ([]nativeCategory, error) {
		body, err := d.fetchProviderText(ctx, d.providerBaseURL(source)+"/videos", d.providerBaseURL(source)+"/")
		if err != nil {
			return nil, err
		}
		return parseHuangguoVideoCategories(body), nil
	},
	sourceYeguo: func(_ *nativeEngine, d *Downloader, ctx context.Context, _ string, _ bool) ([]nativeCategory, error) {
		return d.fetchYeguoCategories(ctx)
	},
	sourceDSD: func(_ *nativeEngine, d *Downloader, ctx context.Context, _ string, force bool) ([]nativeCategory, error) {
		return d.fetchDSDCategories(ctx, force)
	},
}

// categorySourceKnown 报告某源是否有内置的分类实现。
func categorySourceKnown(source string) bool {
	canonical := canonicalProviderSource(source)
	if _, ok := fixedCategorySets[canonical]; ok {
		return true
	}
	_, ok := categoryFetchers[canonical]
	return ok
}
