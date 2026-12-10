package core

import "context"

// sourceChapterFetch 是「某个源如何取剧集列表」的统一签名，返回展示标题与章节。
//
// 在表出现之前，这段分发是 GetHuangguoChapters 里的一个 switch：
// 每加一个源就多一个 case，且只有主程序能改。改成表之后，
// 新增源只是在这里加一行，分发函数本身不再认识任何站点。
type sourceChapterFetch func(d *Downloader, ctx context.Context, source, sourceID string) (string, []Chapter, error)

// sourceChapterTable 是剧集抓取的唯一分发表。
// 表外源走 moduleDetail（运行时导入的 JS 模块）。
var sourceChapterTable = map[string]sourceChapterFetch{
	sourceHuangdou: func(d *Downloader, ctx context.Context, _, sourceID string) (string, []Chapter, error) {
		return d.fetchHuangdouChapters(ctx, sourceID)
	},
	sourceYeguo: func(d *Downloader, ctx context.Context, _, sourceID string) (string, []Chapter, error) {
		drama, chapters, err := d.fetchYeguoDetail(ctx, sourceID)
		return drama.DisplayTitle(), chapters, err
	},
	sourceDSD: func(d *Downloader, ctx context.Context, _, sourceID string) (string, []Chapter, error) {
		drama, chapters, err := d.fetchDSDDetail(ctx, sourceID)
		return drama.DisplayTitle(), chapters, err
	},
	sourceHuangguoMain: func(d *Downloader, ctx context.Context, _, sourceID string) (string, []Chapter, error) {
		drama, chapters, err := d.fetchHuangguoWebDetail(ctx, sourceID)
		return drama.DisplayTitle(), chapters, err
	},
	sourceHuangguoSelected: func(d *Downloader, ctx context.Context, source, sourceID string) (string, []Chapter, error) {
		drama, chapters, err := d.fetchHuangguoPortalDetail(ctx, source, sourceID)
		return drama.DisplayTitle(), chapters, err
	},
	sourceHuangguoWelfare: func(d *Downloader, ctx context.Context, source, sourceID string) (string, []Chapter, error) {
		drama, chapters, err := d.fetchHuangguoPortalDetail(ctx, source, sourceID)
		return drama.DisplayTitle(), chapters, err
	},
	sourceCloudFront: func(d *Downloader, ctx context.Context, _, sourceID string) (string, []Chapter, error) {
		return d.fetchLegacyChapters(ctx, sourceID)
	},
}

// chapterSourceKnown 报告某源是否有内置的剧集抓取实现。
func chapterSourceKnown(source string) bool {
	_, ok := sourceChapterTable[canonicalProviderSource(source)]
	return ok
}
