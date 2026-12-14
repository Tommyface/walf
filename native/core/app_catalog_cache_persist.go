package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"time"
)

func (engine *nativeEngine) saveCatalogCache(source string, result *nativeCatalogResult) error {
	engine.mu.Lock()
	defer engine.mu.Unlock()
	previous := engine.catalogs[source]
	state := engine.catalogStates[source]
	var items []nativeDrama
	if result.Page == 1 {
		items = result.Items
		if len(previous) > 0 {
			old := make(map[string]nativeDrama, len(previous))
			for _, item := range previous {
				old[item.ID] = item
			}
			for index, item := range items {
				items[index] = mergeNativeDrama(old[item.ID], item)
			}
			fresh := make(map[string]bool, len(items))
			for _, item := range items {
				fresh[item.ID] = true
			}
			for _, item := range previous {
				if !fresh[item.ID] {
					items = append(items, item)
				}
			}
			result.Items = items
			result.Page = max(1, state.Page)
			if source != sourceHongguo && state.Page > 1 {
				result.HasMore = state.HasMore
			}
		}
	} else {
		items = mergeNativeCatalog(previous, result.Items)
		if result.Page < state.Page {
			result.Page, result.HasMore = state.Page, state.HasMore
		}
	}
	engine.catalogs[source] = items
	if result.hongguo != nil {
		engine.hongguoCatalog = cloneHongguoCatalogState(result.hongguo)
	}
	if result.Warning != "" {
		result.Page = max(1, state.Page)
		result.HasMore = true
	}
	state.Page, state.HasMore = result.Page, result.HasMore
	state.Warning = result.Warning
	if result.Warning == "" {
		state.UpdatedAt = time.Now()
		result.Fresh = true
	}
	engine.catalogStates[source] = state
	if base, _, categorized := strings.Cut(source, "|"); categorized {
		engine.catalogs[base] = mergeNativeCatalog(engine.catalogs[base], items)
	}
	// 不在这里同步落盘：一轮刷新会连续抓多个源，交给防抖定时器合并。
	engine.scheduleCatalogSaveLocked()
	result.saveError = engine.catalogSaveError
	if result.saveError != nil {
		result.Warning = joinNativeWarnings(result.Warning, result.saveError.Error())
		result.Fresh, result.HasMore = false, true
	}
	return result.saveError
}

// nativeCatalogSaveDelay 是剧库落盘的防抖窗口。
//
// 一轮剧库刷新里每个站源抓完都会写一次，源越多写得越多。合并成一个窗口
// 之后，连续抓取只在安静下来时落一次盘；加上写文件放到锁外，首页的
// 读取类 IPC 不会被 IO 堵住。
const nativeCatalogSaveDelay = 1200 * time.Millisecond

// scheduleCatalogSaveLocked 申请一次延迟落盘；调用方必须持有 engine.mu。
func (engine *nativeEngine) scheduleCatalogSaveLocked() {
	if engine.catalogSaveTimer != nil {
		engine.catalogSaveTimer.Stop()
	}
	engine.catalogSaveTimer = time.AfterFunc(nativeCatalogSaveDelay, func() {
		engine.mu.Lock()
		engine.catalogSaveTimer = nil
		// 分片落盘：每个源一个文件，源数据互不影响。
		err := engine.saveCatalogShards(false)
		engine.mu.Unlock()
		engine.mu.Lock()
		engine.catalogSaveError = nativeSaveError("剧库", err)
		if err == nil {
			engine.finishCatalogSaveLocked()
		} else {
			engine.markCatalogSavePendingLocked()
		}
		engine.mu.Unlock()
	})
}

// flushCatalogSave 立即落盘并取消待执行的防抖定时器。
// 切后台、退出前调用，避免最后一批更新丢在定时器里。
func (engine *nativeEngine) flushCatalogSave() error {
	engine.mu.Lock()
	defer engine.mu.Unlock()
	if engine.catalogSaveTimer != nil {
		engine.catalogSaveTimer.Stop()
		engine.catalogSaveTimer = nil
	}
	return engine.writeCatalogDiskLocked()
}

// marshalCatalogDiskLocked 序列化剧库快照；调用方必须持有 engine.mu。
func (engine *nativeEngine) marshalCatalogDiskLocked() ([]byte, error) {
	body, err := json.Marshal(nativeCatalogDisk{Version: 3, Catalogs: engine.catalogs, States: engine.catalogStates, Categories: engine.categoryOptions, HongguoApp: engine.hongguoCatalog, Recommendations: engine.recommendations})
	if err == nil && len(body) > nativeCatalogMaxBytes {
		err = errNativeCatalogLimit
	}
	return body, err
}

func (engine *nativeEngine) writeCatalogDiskLocked() error {
	// force=true：切后台/退出前必须把当前状态完整写下去。
	err := engine.saveCatalogShards(true)
	engine.catalogSaveError = nativeSaveError("剧库", err)
	if err == nil {
		engine.finishCatalogSaveLocked()
	} else {
		engine.markCatalogSavePendingLocked()
	}
	return engine.catalogSaveError
}

func writeNativeCacheFile(path string, data []byte) error {
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return err
	}
	temporary, err := os.CreateTemp(filepath.Dir(path), ".cache-write-*")
	if err != nil {
		return err
	}
	defer os.Remove(temporary.Name())
	_, writeErr := temporary.Write(data)
	if writeErr == nil {
		writeErr = temporary.Sync()
	}
	closeErr := temporary.Close()
	if writeErr != nil {
		return writeErr
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(temporary.Name(), path)
}

func (engine *nativeEngine) saveDetailMetadata(drama nativeDrama) error {
	engine.mu.Lock()
	defer engine.mu.Unlock()
	changed := false
	for _, items := range engine.catalogs {
		for index := range items {
			if items[index].ID == drama.ID {
				items[index] = mergeNativeDrama(items[index], drama)
				changed = true
			}
		}
	}
	if changed {
		return engine.writeCatalogDiskLocked()
	}
	return nil
}

// loadCatalogShards 从分片目录恢复剧库；返回 true 表示至少恢复了一个源。
func (engine *nativeEngine) loadCatalogShards() bool {
	directory := engine.directory
	names := listCatalogShards(directory)
	if len(names) == 0 {
		return false
	}
	loaded := 0
	for _, name := range names {
		shard, ok := readCatalogShard(directory, name)
		if !ok {
			// 单个分片损坏只丢这个源，不影响其余源。
			continue
		}
		source := canonicalProviderSource(shard.Source)
		if source == "" {
			continue
		}
		items := make([]nativeDrama, len(shard.Items))
		for index, item := range shard.Items {
			items[index] = migrateNativeDrama(item)
		}
		engine.catalogs[source] = items
		engine.catalogStates[source] = shard.State
		if len(shard.Categories) > 0 {
			if engine.categoryOptions == nil {
				engine.categoryOptions = map[string][]nativeCategory{}
			}
			engine.categoryOptions[source] = shard.Categories
		}
		if shard.HongguoApp != nil {
			engine.hongguoCatalog = cloneHongguoCatalogState(shard.HongguoApp)
			if engine.downloader != nil {
				engine.downloader.restoreHongguoCatalog(shard.HongguoApp)
			}
		}
		loaded++
	}
	return loaded > 0
}

// saveCatalogShards 按源写分片，并更新索引。调用方必须持有 engine.mu。
//
// 只写「内容有变化」的源：分片文件按 source 命名，重写未变化的源没有意义，
// 而且源越多写盘越慢。变化判定用 bytes 长度 + 状态时间戳，代价远低于序列化。
func (engine *nativeEngine) saveCatalogShards(force bool) error {
	directory := engine.directory
	index := readCatalogShardIndex(directory)
	updated := make(map[string]catalogShardMeta, len(engine.catalogs))
	var firstErr error
	for source, items := range engine.catalogs {
		state := engine.catalogStates[source]
		meta, seen := index.Shards[safeShardName(source)]
		if !force && seen && meta.SavedAt.Equal(state.UpdatedAt) && meta.SavedAt.After(time.Time{}) {
			updated[safeShardName(source)] = meta
			continue
		}
		shard := catalogShard{
			Source: source,
			Items:  items,
			State:  state,
		}
		if categories, ok := engine.categoryOptions[source]; ok {
			shard.Categories = categories
		}
		if supplement, ok := shardAppSupplements[source]; ok {
			if value := supplement(engine); value != nil {
				shard.HongguoApp = value
			}
		}
		written, err := writeCatalogShard(directory, shard)
		if err != nil {
			if firstErr == nil {
				firstErr = err
			}
			continue
		}
		updated[safeShardName(source)] = written
	}
	// 先按总量做 LRU 淘汰，再按保留期清理，最后落索引——顺序反了会把刚淘汰的键写回索引。
	keep := make(map[string]bool, len(engine.catalogs))
	for source := range engine.catalogs {
		keep[safeShardName(source)] = true
	}
	updated, _ = enforceCatalogShardBudget(directory, updated, keep, catalogShardBudgetBytes)
	if err := writeCatalogShardIndex(directory, updated); err != nil && firstErr == nil {
		firstErr = err
	}
	// 清理长期不再更新的分片（例如源被删除后残留的目录）。
	pruneCatalogShards(directory, keep, 30*24*time.Hour)
	return firstErr
}
