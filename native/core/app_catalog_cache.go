package core

import (
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"time"
)

const nativeCatalogTTL = 15 * time.Minute

// nativeCatalogStaleServeLimit 是「旧快照仍然先给用户看」的上限。
// 超过这个时长就同步联网刷新，避免首屏长期停在陈旧内容上。
const nativeCatalogStaleServeLimit = 6 * time.Hour

type nativeCatalogState struct {
	UpdatedAt time.Time `json:"updatedAt"`
	Page      int       `json:"page"`
	HasMore   bool      `json:"hasMore"`
	Warning   string    `json:"warning,omitempty"`
}

type nativeCatalogDisk struct {
	Version         int                                  `json:"version"`
	Catalogs        map[string][]nativeDrama             `json:"catalogs"`
	States          map[string]nativeCatalogState        `json:"states"`
	Categories      map[string][]nativeCategory          `json:"categories,omitempty"`
	HongguoApp      *hongguoCatalogState                 `json:"hongguoApp,omitempty"`
	Recommendations map[string]nativeRecommendationState `json:"recommendations,omitempty"`
}

// loadCatalogCache 读取剧库缓存。
//
// 优先读按源分片（catalogs/<source>.json）；分片目录不存在时回落到旧的单文件
// catalogs.json，保证升级后第一次启动不丢历史缓存。
func (engine *nativeEngine) loadCatalogCache() {
	if engine.loadCatalogShards() {
		return
	}
	file, err := os.Open(filepath.Join(engine.directory, "catalogs.json"))
	if err != nil {
		return
	}
	defer file.Close()
	body, err := io.ReadAll(io.LimitReader(file, nativeCatalogMaxBytes+1))
	if err != nil || len(body) > nativeCatalogMaxBytes {
		return
	}
	var disk nativeCatalogDisk
	if json.Unmarshal(body, &disk) == nil && (disk.Version == 2 || disk.Version == 3) {
		// 磁盘为空时不要覆盖内存里已经抓到的剧库：旧单文件可能是空的或过期快照，
		// 一旦覆盖，界面上的部数会从有变 0，看起来就像"更新进度丢了"。
		if len(disk.Catalogs) > 0 {
			engine.catalogs = disk.Catalogs
			for _, items := range engine.catalogs {
				for index := range items {
					items[index] = migrateNativeDrama(items[index])
				}
			}
		}
		if disk.States != nil {
			engine.catalogStates = disk.States
		}
		engine.categoryOptions = disk.Categories
		engine.recommendations = make(map[string]nativeRecommendationState)
		for genre, state := range disk.Recommendations {
			if genre == state.Query.Genre && state.Query.validate() == nil && state.Page > 0 {
				engine.recommendations[genre] = state
			}
		}
		engine.hongguoCatalog = cloneHongguoCatalogState(disk.HongguoApp)
		if engine.downloader != nil {
			engine.downloader.restoreHongguoCatalog(disk.HongguoApp)
			if disk.HongguoApp != nil {
				engine.hongguoCatalog = engine.downloader.hongguoCatalogSnapshot()
			}
		}
		return
	}
	var legacy map[string][]nativeDrama
	if json.Unmarshal(body, &legacy) == nil && len(legacy) > 0 {
		engine.catalogs = legacy
		for _, items := range engine.catalogs {
			for index := range items {
				items[index] = migrateNativeDrama(items[index])
			}
		}
	}
}

func migrateNativeDrama(drama nativeDrama) nativeDrama {
	if drama.MetadataSchema == 0 && legacyVipDropSources[canonicalProviderSource(drama.Source)] && drama.VIP != nil && !*drama.VIP {
		drama.VIP = nil
	}
	drama.MetadataSchema = 1
	return drama
}

// cachedMany 一次取多个站源的目录缓存。首屏 read-through 场景下
// 每源一次 cached IPC 会把首帧拆成 N 次调用；合并成单次后，
// 首屏只读一次内存就拿到全部卡片。
func (engine *nativeEngine) cachedMany(sources []string) map[string]nativeCatalogResult {
	out := make(map[string]nativeCatalogResult, len(sources))
	engine.mu.Lock()
	defer engine.mu.Unlock()
	for _, raw := range sources {
		source := canonicalProviderSource(raw)
		if source == "" {
			continue
		}
		if _, ok := out[source]; ok {
			continue
		}
		items := append([]nativeDrama{}, engine.catalogs[source]...)
		for index := range items {
			items[index].Cover = repairLegacyCoverURL(items[index])
		}
		state, found := engine.catalogStates[source]
		age := time.Since(state.UpdatedAt)
		result := nativeCatalogResult{
			Items: items, Page: max(1, state.Page), HasMore: !found || state.HasMore,
			Fresh:   len(items) > 0 && state.Warning == "" && !state.UpdatedAt.IsZero() && age >= 0 && age < nativeCatalogTTL,
			Warning: state.Warning,
		}
		if engine.catalogSaveError != nil {
			result.Warning = joinNativeWarnings(result.Warning, engine.catalogSaveError.Error())
			result.Fresh, result.HasMore = false, true
		}
		out[source] = result
	}
	return out
}

func (engine *nativeEngine) nativeCached(source string) nativeCatalogResult {
	source = canonicalProviderSource(source)
	engine.mu.Lock()
	defer engine.mu.Unlock()
	items := append([]nativeDrama{}, engine.catalogs[source]...)
	for index := range items {
		items[index].Cover = repairLegacyCoverURL(items[index])
	}
	state, found := engine.catalogStates[source]
	age := time.Since(state.UpdatedAt)
	result := nativeCatalogResult{
		Items: items, Page: max(1, state.Page), HasMore: !found || state.HasMore,
		Fresh:   len(items) > 0 && state.Warning == "" && !state.UpdatedAt.IsZero() && age >= 0 && age < nativeCatalogTTL,
		Warning: state.Warning,
	}
	if engine.catalogSaveError != nil {
		result.Warning = joinNativeWarnings(result.Warning, engine.catalogSaveError.Error())
		result.saveError = engine.catalogSaveError
		result.Fresh, result.HasMore = false, true
	}
	return result
}

func mergeNativeCatalog(first, second []nativeDrama) []nativeDrama {
	// 与 ai0by 快照对齐：first 自身也可能含重复 id（多轮并集 / 增量合并产物），
	// 先内部去重再并 second，避免同一部剧出现两张卡。
	items := make([]nativeDrama, 0, len(first)+len(second))
	indices := make(map[string]int, len(first)+len(second))
	for _, item := range first {
		if item.ID == "" {
			items = append(items, item)
			continue
		}
		if index, found := indices[item.ID]; found {
			items[index] = mergeNativeDrama(items[index], item)
			continue
		}
		indices[item.ID] = len(items)
		items = append(items, item)
	}
	for _, item := range second {
		if item.ID == "" {
			items = append(items, item)
			continue
		}
		if index, found := indices[item.ID]; found {
			items[index] = mergeNativeDrama(items[index], item)
		} else {
			indices[item.ID] = len(items)
			items = append(items, item)
		}
	}
	return items
}

func mergeNativeDrama(previous, fresh nativeDrama) nativeDrama {
	previous, fresh = migrateNativeDrama(previous), migrateNativeDrama(fresh)
	if previous.ID != "" && fresh.ID != previous.ID {
		return fresh
	}
	if fresh.Source == "" {
		fresh.Source = previous.Source
	}
	if fresh.SourceID == "" {
		fresh.SourceID = previous.SourceID
	}
	if fresh.Title == "" || fresh.Title == "短剧" {
		fresh.Title = previous.Title
	}
	if fresh.Description == "" {
		fresh.Description = previous.Description
	}
	if fresh.Cover == "" {
		fresh.Cover = previous.Cover
	}
	if fresh.Category == "" || nativeGenericCategory(fresh.Category) && previous.Category != "" && !nativeGenericCategory(previous.Category) {
		fresh.Category = previous.Category
	}
	if fresh.Episodes == 0 {
		fresh.Episodes = previous.Episodes
	}
	if fresh.VIP == nil {
		fresh.VIP = previous.VIP
	}
	if fresh.Heat == "" {
		fresh.Heat = previous.Heat
	}
	if fresh.Views == "" {
		fresh.Views = previous.Views
	}
	if fresh.OnlineDate == "" {
		fresh.OnlineDate = previous.OnlineDate
	}
	if len(fresh.Tags) == 0 {
		fresh.Tags = previous.Tags
	}
	if fresh.ReleaseStatus == "" || fresh.ReleaseStatus == "unknown" {
		fresh.ReleaseStatus = previous.ReleaseStatus
	}
	return fresh
}

func nativeGenericCategory(category string) bool {
	switch category {
	case "短剧", "真人剧", "漫剧", "AI剧", "AI 剧", "AI短剧", "AI 短剧", "AI漫剧", "AI 漫剧":
		return true
	}
	return false
}
