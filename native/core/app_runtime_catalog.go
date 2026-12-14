package core

import (
	"context"
	"errors"
	"strings"
)

// nativeCatalog 是目录/搜索的唯一取数入口。
// 干净版主程序不内置任何站源解析：数据只来自两个来源——
//  1. 已安装的 JS 站源模块（moduleRegistry / SourceAdapters）；
//  2. 用户运行时注入的自定义苹果CMS源（通用协议，非内置站点）。
//
// 缓存层（nativeCached / saveCatalogCache）保留，但只缓存上述来源的结果。
func (engine *nativeEngine) nativeCatalog(ctx context.Context, input nativeInput) (nativeCatalogResult, error) {
	source := canonicalProviderSource(input.Source)
	category := strings.TrimSpace(input.Category)
	query := strings.TrimSpace(input.Query)
	page := max(1, input.Page)
	result := nativeCatalogResult{Items: []nativeDrama{}, Page: page}

	// 自定义苹果CMS源：协议解析在 maccms 通用层，不属于内置站源。
	if isCustomSource(source) {
		d := engine.downloader
		if d.customSources == nil {
			return result, errors.New("自定义站源配置已失效，请重新添加")
		}
		cfg, ok := d.customSources.get(source)
		if !ok {
			return result, errors.New("自定义站源配置已失效，请重新添加")
		}
		if cfg.Type != "maccms" {
			return result, errors.New("自定义站源类型不支持")
		}
		items, more, err := d.fetchMaccmsCatalogPage(ctx, source, page, query)
		if err != nil {
			return result, err
		}
		for _, drama := range items {
			result.Items = append(result.Items, nativeNormalize(drama))
		}
		result.HasMore = more
		return result, nil
	}

	// 已安装模块接管：无模块则明确提示安装，绝不回落到内置实现。
	if moduleSource(source) == nil {
		return result, errUnknownSource(source)
	}
	items, more, err := engine.downloader.moduleCatalog(ctx, source, page, category, query)
	if err != nil {
		return result, err
	}
	for _, drama := range items {
		result.Items = append(result.Items, nativeNormalize(drama))
	}
	result.HasMore = more
	// 目录结果按源落本地分片，冷启动可直接恢复；搜索结果不进剧库。
	if query == "" {
		engine.saveCatalogCache(nativeCatalogKey(source, category), &result)
	}
	return result, nil
}

func (engine *nativeEngine) nativeDetail(ctx context.Context, drama nativeDrama) (any, error) {
	source, sourceID, valid := splitProviderDramaID(drama.ID)
	if !valid {
		return nil, errors.New("剧集信息无效，请刷新剧库")
	}

	var raw Drama
	var chapters []Chapter
	var err error
	if isCustomSource(source) {
		d := engine.downloader
		if d.customSources == nil {
			return nil, errors.New("自定义站源配置已失效，请重新添加")
		}
		cfg, ok := d.customSources.get(source)
		if !ok || cfg.Type != "maccms" {
			return nil, errors.New("自定义站源配置已失效或类型不支持")
		}
		raw, chapters, err = d.fetchMaccmsDetail(ctx, source, sourceID)
	} else if moduleSource(source) != nil {
		raw, chapters, err = engine.downloader.moduleDetail(ctx, source, sourceID)
	} else {
		return nil, errUnknownSource(source)
	}
	if err != nil {
		return nil, err
	}
	if len(chapters) == 0 {
		return nil, errors.New("该剧暂时没有可播放的分集")
	}

	normalized := nativeNormalize(raw)
	if strings.TrimSpace(normalized.Title) == "" {
		normalized = drama
	}
	normalized.Source, normalized.SourceID, normalized.Episodes = source, sourceID, len(chapters)
	warning := ""
	if err := engine.saveDetailMetadata(normalized); err != nil {
		warning = err.Error()
	}
	return map[string]any{"drama": normalized, "chapters": chapters, "warning": warning}, nil
}

func (engine *nativeEngine) nativeResolve(ctx context.Context, input nativeInput) (nativePlan, error) {
	if _, _, valid := splitProviderDramaID(input.Drama.ID); !valid {
		return nativePlan{}, errors.New("剧集信息无效")
	}
	if !input.Force && engine.downloads != nil {
		if plan, found, err := engine.downloads.localPlan(input.Drama.ID, input.Index); found || err != nil {
			if input.Action != "prepareHandoff" || !errors.Is(err, errNativeLocalFile) {
				return plan, err
			}
		}
	}
	task := Task{DramaID: input.Drama.ID, DramaTitle: input.Drama.Title, Chapter: input.Chapter, Index: input.Index}
	media, err := engine.downloader.resolveProviderMedia(ctx, task)
	if err != nil {
		return nativePlan{}, err
	}
	choice := nativePlaybackChoices(media, input.Quality)
	if series, video, valid := hongguoPlaybackIDs(task); valid {
		choice.danmakuSeries, choice.danmakuVideo = series, video
	}
	return engine.nativeOpenPlayback(ctx, choice)
}
