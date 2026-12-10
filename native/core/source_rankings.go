package core

import (
	"context"
	"strings"
)

// rankingCatalogFunc 用该源的目录接口抓一页榜单内容。
type rankingCatalogFunc func(d *Downloader, ctx context.Context, source string, page int, category string) ([]Drama, bool, error)

// rankingCatalogTable 取代 fetchCatalogRankingPage 里的按源 switch。
var rankingCatalogTable = map[string]rankingCatalogFunc{
	sourceYeguo: func(d *Downloader, ctx context.Context, _ string, page int, category string) ([]Drama, bool, error) {
		return d.fetchYeguoCatalogPage(ctx, page, category, "")
	},
	sourceDSD: func(d *Downloader, ctx context.Context, _ string, page int, category string) ([]Drama, bool, error) {
		return d.fetchDSDCatalogPage(ctx, page, category, "")
	},
}

// singlePageRankingBoards 是只有一页的榜单：翻页直接报错，不空转网络。
var singlePageRankingBoards = map[string]bool{
	sourceHuangguoAI: true,
	sourceDSD:        true,
}

// rankingCategoryFixers 修正榜单分类 id：榜单页给的占位值经站点接口要换一种写法。
var rankingCategoryFixers = map[string]func(d *Downloader, ctx context.Context, category string) string{
	sourceYeguo: func(d *Downloader, ctx context.Context, category string) string {
		if category != "recommend" {
			return category
		}
		categories, err := d.fetchYeguoCategories(ctx)
		if err != nil {
			return ""
		}
		for _, item := range categories {
			if strings.HasPrefix(item.ID, "recommend:") {
				return item.ID
			}
		}
		return ""
	},
}

// rankingSinglePageOnly 表示该源的榜单接口不支持翻页，HasMore 恒为 false。
var rankingSinglePageOnly = map[string]bool{
	sourceDSD: true,
}
