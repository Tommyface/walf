package core

import (
	"context"
	"errors"
	"regexp"
	"strings"
)

type nativeCategory struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

var nativeAICategories = []nativeCategory{
	{ID: "ai-duanju", Name: "AI 短剧"},
	{ID: "ai-manju", Name: "AI 漫剧"},
	{ID: "ai-huanlian", Name: "AI 换脸"},
	{ID: "ai-mogai", Name: "AI 魔改"},
}

func nativeCatalogKey(source, category string) string {
	source = canonicalProviderSource(source)
	if category = strings.TrimSpace(category); category != "" {
		return source + "|" + category
	}
	return source
}

func validNativeCategory(source, category string) bool {
	if category == "" {
		return true
	}
	if len(category) > 128 || strings.ContainsAny(category, "|/\\\x00\r\n") {
		return false
	}
	// 模块自己声明的分类由模块负责解释，宿主只做通用字符校验。
	canonical := canonicalProviderSource(source)
	if moduleTakesOver(canonical) {
		return true
	}
	if validate, ok := categoryValidators[canonical]; ok {
		return validate(category)
	}
	return false
}

func (engine *nativeEngine) nativeCategories(ctx context.Context, source string, force bool) ([]nativeCategory, error) {
	source = canonicalProviderSource(source)
	all := []nativeCategory{{Name: "全部"}}
	if moduleTakesOver(source) {
		items, err := engine.downloader.moduleCategories(ctx, source, force)
		if err != nil {
			return nil, err
		}
		for _, item := range items {
			if validNativeCategory(source, item.ID) && item.Name != "" {
				all = append(all, nativeCategory{ID: item.ID, Name: item.Name})
			}
		}
		if len(all) == 1 {
			return nil, errors.New("站源暂未返回内容分类，请稍后重试")
		}
		engine.mu.Lock()
		if engine.categoryOptions == nil {
			engine.categoryOptions = map[string][]nativeCategory{}
		}
		engine.categoryOptions[source] = all
		engine.mu.Unlock()
		engine.scheduleCatalogSaveLocked()
		return all, nil
	}
	if set, ok := fixedCategorySets[source]; ok {
		return append(all, set...), nil
	}
	fetch, ok := categoryFetchers[source]
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	categories, err := fetch(engine, engine.downloader, ctx, source, force)
	if err != nil {
		return nil, err
	}
	all = append(all, categories...)
	if len(all) == 1 {
		return nil, errors.New("站源暂未返回内容分类，请稍后重试")
	}
	engine.mu.Lock()
	if engine.categoryOptions == nil {
		engine.categoryOptions = map[string][]nativeCategory{}
	}
	engine.categoryOptions[source] = all
	engine.writeCatalogDiskLocked()
	engine.mu.Unlock()
	return all, nil
}

var categoryAnchorPattern = regexp.MustCompile(`(?is)<a\b([^>]*)>(.*?)</a>`)
var categoryTextPattern = regexp.MustCompile(`(?s)<[^>]*>`)

