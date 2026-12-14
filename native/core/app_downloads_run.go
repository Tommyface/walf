package core

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

func (manager *nativeDownloads) run(ctx context.Context, job nativeDownloadJob) {
	defer manager.workers.Done()
	result, err := manager.transfer(ctx, job)
	interrupted := ctx.Err() != nil
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if cancel := manager.active[job.ID]; cancel != nil {
		cancel()
	}
	delete(manager.active, job.ID)
	record := manager.jobs[job.ID]
	if record == nil {
		return
	}
	switch {
	case record.State == "removing":
		if removeErr := os.RemoveAll(manager.jobDirectory(job)); removeErr == nil {
			delete(manager.jobs, job.ID)
		} else {
			record.State, record.Error = "failed", "文件无法删除，请稍后重试"
		}
	case err == nil:
		record.State, record.Progress = "completed", 1
		record.File, record.Key, record.ActualQuality = result.file, result.key, result.quality
		record.Revision++
		record.Error = ""
	case record.State == "downloading":
		record.State = "failed"
		if interrupted {
			record.Error = "下载已中断，点击重试可继续"
		} else {
			record.Error = publicError(err).Error()
		}
	}
	if saveErr := manager.saveLocked(); saveErr != nil && manager.jobs[job.ID] != nil {
		record.State, record.Error = "failed", saveErr.Error()
	}
	manager.scheduleLocked()
}

func (manager *nativeDownloads) transfer(ctx context.Context, job nativeDownloadJob) (nativeDownloadResult, error) {
	media, err := manager.resolve(ctx, job)
	if err != nil {
		return nativeDownloadResult{}, err
	}
	choices := nativePlaybackChoices(media, job.Quality).media
	if len(choices) == 0 {
		return nativeDownloadResult{}, errors.New("该集没有可用的下载地址")
	}
	var result nativeDownloadResult
	for _, option := range choices[:min(3, len(choices))] {
		if err = ctx.Err(); err != nil {
			break
		}
		result, err = manager.transferMedia(ctx, job, option)
		if err == nil {
			return result, nil
		}
	}
	return nativeDownloadResult{}, err
}

func (manager *nativeDownloads) localPlan(drama string, index int) (nativePlan, bool, error) {
	if !nativeDramaAvailable(nativeDrama{ID: drama}) {
		return nativePlan{}, false, errNativeBuildSource
	}
	manager.mu.Lock()
	defer manager.mu.Unlock()
	record := manager.jobs[nativeDownloadID(drama, index)]
	if record == nil {
		return nativePlan{}, false, nil
	}
	if !nativeDownloadAvailable(record.nativeDownloadJob) {
		return nativePlan{}, false, errNativeBuildSource
	}
	if record.State != "completed" {
		if record.File != "" {
			return nativePlan{}, true, errNativeLocalFile
		}
		return nativePlan{}, false, nil
	}
	path := filepath.Join(manager.jobDirectory(record.nativeDownloadJob), record.File)
	if !manager.localFilesValid(*record) {
		record.State, record.Error = "failed", "本地文件缺失，请重新下载"
		record.Archived = false
		_ = manager.saveLocked()
		return nativePlan{}, true, errNativeLocalFile
	}
	return nativePlan{URL: path, Key: record.Key, Local: true, Quality: record.ActualQuality,
		Qualities: []int{}, Headers: map[string]string{}, RouteCount: 1}, true, nil
}

func (manager *nativeDownloads) close() {
	manager.mu.Lock()
	manager.closed = true
	for id, cancel := range manager.active {
		if job := manager.jobs[id]; job != nil && job.State == "downloading" {
			job.State = "paused"
		}
		cancel()
	}
	_ = manager.saveLocked()
	manager.mu.Unlock()
	manager.workers.Wait()
}

func nativeDownloadError(status int) error {
	return fmt.Errorf("媒体服务器返回 HTTP %d，请稍后重试", status)
}
