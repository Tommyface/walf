package core

import (
	"context"
	"errors"
	"strconv"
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

// rankingPageFunc 抓取榜单的某一页。
type rankingPageFunc func(d *Downloader, ctx context.Context, board rankingBoard, page int) (rankingPage, error)

// rankingPageTable 取代 fetchRankingPage 里的按源 switch。
var rankingPageTable = map[string]rankingPageFunc{
	sourceHongguo: func(d *Downloader, ctx context.Context, board rankingBoard, page int) (rankingPage, error) {
		return d.fetchHongguoRankingPage(ctx, board, page)
	},
	sourceHuangdou: func(d *Downloader, ctx context.Context, board rankingBoard, page int) (rankingPage, error) {
		var decoded any
		err := newHuangdouAPIClient(d).call(ctx, "/drama/rank", map[string]any{"tab": board.upstreamKey, "page": strconv.Itoa(page)}, &decoded)
		if err != nil {
			return rankingPage{}, err
		}
		return parseHuangdouRanking(decoded, page)
	},
	sourceHuangguoAI: func(d *Downloader, ctx context.Context, board rankingBoard, page int) (rankingPage, error) {
		if page != 1 {
			return rankingPage{}, errors.New("该榜单只有一页")
		}
		pageURL := d.providerBaseURL(sourceHuangguoAI) + "/ranks/" + board.path + "/"
		body, err := d.fetchProviderText(ctx, pageURL, d.providerBaseURL(sourceHuangguoAI)+"/")
		if err != nil {
			return rankingPage{}, err
		}
		return parseHuangguoRanking(body, board)
	},
	sourceHuangju: func(d *Downloader, ctx context.Context, board rankingBoard, page int) (rankingPage, error) {
		return d.fetchCatalogRankingPage(ctx, board, page)
	},
	sourceYeguo: func(d *Downloader, ctx context.Context, board rankingBoard, page int) (rankingPage, error) {
		return d.fetchCatalogRankingPage(ctx, board, page)
	},
	sourceDSD: func(d *Downloader, ctx context.Context, board rankingBoard, page int) (rankingPage, error) {
		return d.fetchCatalogRankingPage(ctx, board, page)
	},
}
