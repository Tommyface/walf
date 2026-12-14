package core

import (
	"context"
	"errors"
	"strings"
	"time"
)

var sourceTaskSlots = make(chan struct{}, 3)

func (engine *nativeEngine) runSourceTask(ctx context.Context, source, operation string, drama nativeDrama, task *nativeSourceTask) {
	var err error
	select {
	case sourceTaskSlots <- struct{}{}:
		defer func() { <-sourceTaskSlots }()
	case <-ctx.Done():
		engine.mu.Lock()
		delete(engine.sourceTasks, source)
		record := engine.sourceRecords[source]
		record.Running, record.FinishedAt = false, time.Now()
		record.Stage, record.Error = "已停止", "已保留更新内容，可稍后继续"
		engine.sourceRecords[source] = record
		engine.saveSourceRecordsLocked()
		engine.mu.Unlock()
		return
	}
	defer func() {
		if recover() != nil {
			err = errors.New("站源任务处理失败，已保留缓存")
		}
		task.cancel()
		engine.mu.Lock()
		defer engine.mu.Unlock()
		delete(engine.sourceTasks, source)
		record := engine.sourceRecords[source]
		record.Running, record.FinishedAt = false, time.Now()
		record.Stage = "已完成"
		if err != nil {
			record.Stage, record.Error = "未完成", publicError(err).Error()
			var persistence *nativePersistenceError
			if errors.As(err, &persistence) {
				record.NeedsSave, record.Error = engine.catalogSaveError != nil, ""
				record.Stage = "已保存，可继续更新"
				if record.NeedsSave {
					record.Stage = "等待保存"
				}
			}
			if errors.Is(err, context.Canceled) {
				record.Stage, record.Error = "已停止", "已保留更新内容，可稍后继续"
			}
			if errors.Is(err, context.DeadlineExceeded) {
				record.Error = "本次站源任务超时，已保留更新内容，可继续更新"
			}
			var backoff *requestBackoff
			if errors.As(err, &backoff) {
				record.RetryAt = backoff.until
			}
		}
		engine.sourceRecords[source] = record
		engine.saveSourceRecordsLocked()
	}()
	if operation == "check" || operation == "checkCatalog" {
		err = engine.checkSource(ctx, source, drama, operation == "check")
	} else {
		ctx = context.WithValue(ctx, backgroundCatalogKey{}, true)
		err = engine.updateSource(ctx, source, operation)
	}
}

func (engine *nativeEngine) updateSource(ctx context.Context, source, operation string) error {
	before := engine.nativeCached(source)
	count := len(before.Items)
	defer func() {
		after := len(engine.nativeCached(source).Items)
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) { record.Added = max(0, after-count) })
	}()
	if operation == "update" {
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) { record.Stage = "查找新剧" })
		if err := engine.loadSourceCatalogPage(ctx, source, 1); err != nil {
			return err
		}
	}
	if operation == "more" || operation == "update" {
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) { record.Stage = "继续加载历史分页" })
		limit := 1
		if operation == "update" {
			// 本地已有剧库时只翻一页增量：首页新剧已合并进本地快照，
			// 历史分页留给「继续加载」按次做，避免慢站点每次从头翻满全部页而超时。
			if count > 0 {
				limit = 1
			} else {
				maxPages := engine.downloader.cfg.MaxPagesPerSort
				if maxPages <= 0 {
					maxPages = defaultConfig().MaxPagesPerSort
				}
				limit = max(0, maxPages-1)
			}
		}
		if err := engine.loadMoreSourceCatalogPages(ctx, source, limit); err != nil {
			return err
		}
	}
	if operation == "more" {
		return nil
	}
	items := engine.nativeCached(source).Items
	var pending []nativeDrama
	engine.mu.Lock()
	record := engine.sourceRecords[source]
	start := 0
	for index, drama := range items {
		if drama.ID == record.MetadataCursor {
			start = index + 1
			break
		}
	}
	for scanned := 0; scanned < len(items); scanned++ {
		drama := items[(start+scanned)%len(items)]
		if len(pending) >= 8 {
			break
		}
		if operation == "vipMetadata" && drama.VIP != nil {
			continue
		}
		if operation != "vipMetadata" && time.Since(record.MetadataChecked[drama.ID]) < 24*time.Hour {
			continue
		}
		if time.Now().Before(record.MetadataRetryAt[drama.ID]) {
			continue
		}
		if operation == "metadata" || operation == "vipMetadata" || drama.Episodes <= 0 || drama.Description == "" || moduleVipMetadata(source) && drama.VIP == nil {
			pending = append(pending, drama)
		}
	}
	engine.mu.Unlock()
	engine.changeSourceRecord(source, func(record *nativeSourceRecord) {
		record.Stage, record.Completed, record.Total = "补齐剧集资料", 0, len(pending)
	})
	var failures []error
	for index, drama := range pending {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		result, err := engine.nativeDetail(ctx, drama)
		unknownVIP := false
		if err == nil {
			fresh := result.(map[string]any)["drama"].(nativeDrama)
			var metadataErr error
			if nativeNeedsExtraMetadata(fresh) {
				fresh, metadataErr = engine.nativeExtraMetadata(ctx, fresh)
			}
			unknownVIP = moduleVipMetadata(source) && fresh.VIP == nil
			engine.mu.Lock()
			engine.catalogs[source] = mergeNativeCatalog(engine.catalogs[source], []nativeDrama{fresh})
			for key, items := range engine.catalogs {
				if !strings.HasPrefix(key, source+"|") {
					continue
				}
				for index := range items {
					if items[index].ID == fresh.ID {
						items[index] = mergeNativeDrama(items[index], fresh)
					}
				}
			}
			err = engine.writeCatalogDiskLocked()
			engine.mu.Unlock()
			if err == nil {
				err = metadataErr
			}
		}
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) {
			record.Completed = index + 1
			record.MetadataCursor = drama.ID
			if err == nil {
				if record.MetadataChecked == nil {
					record.MetadataChecked = map[string]time.Time{}
				}
				record.MetadataChecked[drama.ID] = time.Now()
				delete(record.MetadataRetryAt, drama.ID)
				if unknownVIP {
					if record.MetadataRetryAt == nil {
						record.MetadataRetryAt = map[string]time.Time{}
					}
					record.MetadataRetryAt[drama.ID] = time.Now().Add(5 * time.Minute)
				}
			} else if ctx.Err() == nil {
				if record.MetadataRetryAt == nil {
					record.MetadataRetryAt = map[string]time.Time{}
				}
				retry := 5 * time.Minute
				if strings.Contains(err.Error(), "404") {
					retry = 24 * time.Hour
				}
				record.MetadataRetryAt[drama.ID] = time.Now().Add(retry)
			}
		})
		if err != nil {
			var persistence *nativePersistenceError
			if errors.As(err, &persistence) {
				return err
			}
			failures = append(failures, err)
			var backoff *requestBackoff
			if errors.As(err, &backoff) || len(failures) >= 2 {
				break
			}
		}
	}
	return errors.Join(failures...)
}

func (engine *nativeEngine) loadSourceCatalogPage(ctx context.Context, source string, page int) error {
	result, err := engine.nativeCatalog(ctx, nativeInput{Source: source, Page: page, Force: true})
	if err != nil {
		return err
	}
	if result.Warning != "" {
		if result.saveError != nil {
			return result.saveError
		}
		return errors.New(result.Warning)
	}
	return nil
}

func (engine *nativeEngine) loadMoreSourceCatalogPages(ctx context.Context, source string, limit int) error {
	if limit <= 0 {
		return nil
	}
	for loaded := 0; loaded < limit; loaded++ {
		current := engine.nativeCached(source)
		if !current.HasMore {
			return nil
		}
		page := current.Page + 1
		if len(current.Items) == 0 {
			page = 1
		}
		if page > 1000000 {
			return errors.New("站源分页已达到接口范围，已保留目录位置")
		}
		if err := engine.loadSourceCatalogPage(ctx, source, page); err != nil {
			return err
		}
	}
	return nil
}
