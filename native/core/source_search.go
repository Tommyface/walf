package core

import (
	"context"
	"strings"
)

// crossSourceSearchFunc 用站源自己的搜索入口搜一次。
type crossSourceSearchFunc func(d *Downloader, ctx context.Context, source, query string) ([]Drama, error)

// crossSourceSearchTable 取代 crossSourceSearch 里的按源 switch。
// 表外源交给已安装的 JS 模块；模块也没有就返回空，表示该源搜不到。
var crossSourceSearchTable = map[string]crossSourceSearchFunc{
	sourceYeguo: func(d *Downloader, ctx context.Context, _, query string) ([]Drama, error) {
		items, _, err := d.fetchYeguoCatalogPage(ctx, 1, "", query)
		return items, err
	},
	sourceDSD: func(d *Downloader, ctx context.Context, _, query string) ([]Drama, error) {
		items, _, err := d.fetchDSDCatalogPage(ctx, 1, "", query)
		return items, err
	},
	// 黄豆没有独立搜索接口，用搜索榜结果在本地按标题过滤。
	sourceHuangdou: func(d *Downloader, ctx context.Context, _, query string) ([]Drama, error) {
		client := newHuangdouAPIClient(d)
		var decoded any
		if err := client.call(ctx, "/drama/rank", map[string]any{"tab": "search", "page": "1"}, &decoded); err != nil {
			return nil, err
		}
		needle := hongguoSearchText(query)
		var out []Drama
		for _, row := range huangdouList(decoded) {
			drama := huangdouDramaFromMap(row)
			if drama.ID == "" {
				continue
			}
			if strings.Contains(hongguoSearchText(drama.DisplayTitle()), needle) {
				out = append(out, drama)
			}
		}
		return out, nil
	},
}

// crossSourceSearch 用各站源自己的搜索入口。返回空表示该源搜不到。
func (d *Downloader) crossSourceSearch(ctx context.Context, source, query string) ([]Drama, error) {
	if search, ok := crossSourceSearchTable[source]; ok {
		return search(d, ctx, source, query)
	}
	if moduleSource(source) != nil {
		items, _, err := d.moduleCatalog(ctx, source, 1, "", query)
		return items, err
	}
	return nil, nil
}
