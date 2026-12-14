package core

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"sync"
	"time"
)

var errNativeLocalFile = errors.New("本地文件缺失或不完整，请重新下载或选择在线播放")

type nativeDownloadEpisode struct {
	Chapter Chapter `json:"chapter"`
	Index   int     `json:"index"`
}

type nativeDownloadJob struct {
	ID            string      `json:"id"`
	Drama         nativeDrama `json:"drama"`
	Chapter       Chapter     `json:"chapter"`
	Index         int         `json:"index"`
	Quality       int         `json:"quality"`
	ActualQuality int         `json:"actualQuality"`
	State         string      `json:"state"`
	Archived      bool        `json:"archived,omitempty"`
	Folder        string      `json:"folder,omitempty"`
	Bytes         int64       `json:"bytes"`
	Total         int64       `json:"total"`
	Progress      float64     `json:"progress"`
	Error         string      `json:"error,omitempty"`
	Created       int64       `json:"created"`
	Revision      int64       `json:"revision,omitempty"`
}

type nativeDownloadRecord struct {
	nativeDownloadJob
	File string `json:"file,omitempty"`
	Key  string `json:"key,omitempty"`
}

type nativeDownloadResult struct {
	file    string
	key     string
	quality int
}

type nativeDownloads struct {
	mu          sync.Mutex
	root        string
	engine      *nativeEngine
	jobs        map[string]*nativeDownloadRecord
	active      map[string]context.CancelFunc
	closed      bool
	moving      bool
	mediaBusy   bool
	loadErr     error
	workers     sync.WaitGroup
	lastSaved   time.Time
	concurrency int
	bySource    bool
	resolve     func(context.Context, nativeDownloadJob) (providerMedia, error)
}

func nativeDownloadID(drama string, episode int) string {
	hash := sha256.Sum256([]byte(drama + "\x00" + strconv.Itoa(episode)))
	return hex.EncodeToString(hash[:16])
}

func nativeDownloadVersion(job nativeDownloadJob) string {
	version := fmt.Sprintf("%d-%d-%d", job.Created, job.Bytes, job.ActualQuality)
	if job.Revision > 0 {
		version += "-" + strconv.FormatInt(job.Revision, 10)
	}
	return version
}

func (manager *nativeDownloads) unarchivedCountLocked() int {
	count := 0
	for _, job := range manager.jobs {
		if !job.Archived {
			count++
		}
	}
	return count
}

func newNativeDownloads(engine *nativeEngine) *nativeDownloads {
	manager := &nativeDownloads{root: nativeDownloadLocation(engine.directory), engine: engine,
		jobs: map[string]*nativeDownloadRecord{}, active: map[string]context.CancelFunc{}}
	settings := engine.resourceSettings()
	manager.concurrency, manager.bySource = settings.DownloadConcurrency, settings.DownloadBySource
	manager.resolve = func(ctx context.Context, job nativeDownloadJob) (providerMedia, error) {
		return engine.downloader.resolveProviderMedia(ctx, Task{
			DramaID: job.Drama.ID, DramaTitle: job.Drama.Title, Chapter: job.Chapter, Index: job.Index})
	}
	manager.loadErr = manager.load()
	return manager
}

func (manager *nativeDownloads) load() error {
	if err := os.MkdirAll(manager.root, 0700); err != nil {
		return errors.New("无法创建下载目录，请检查存储空间和权限")
	}
	path := filepath.Join(manager.root, "index.json")
	info, err := os.Stat(path)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil || !info.Mode().IsRegular() || info.Size() > 32<<20 {
		return errors.New("无法读取下载记录，原文件已保留")
	}
	data, err := os.ReadFile(path)
	var records []*nativeDownloadRecord
	if err != nil || json.Unmarshal(data, &records) != nil || records == nil {
		return errors.New("下载记录无法解析，原文件已保留")
	}
	seen := map[string]bool{}
	for _, record := range records {
		if record == nil || record.Index < 1 || record.ID != nativeDownloadID(record.Drama.ID, record.Index) || seen[record.ID] {
			return errors.New("下载记录条目无效，原索引和文件已保留")
		}
		seen[record.ID] = true
		if record.Folder != "" && record.Folder != record.Drama.Source+"/"+record.ID {
			return errors.New("下载目录记录无效，原文件已保留")
		}
		if record.File != "" && record.File != "media.mp4" && record.File != "index.m3u8" {
			return errors.New("下载记录文件信息无效，原索引和文件已保留")
		}
		switch record.State {
		case "removing", "downloading", "queued", "paused", "failed", "completed":
		default:
			return errors.New("下载记录状态无效，原索引和文件已保留")
		}
	}
	for _, record := range records {
		record.Drama = migrateNativeDrama(record.Drama)
		if !nativeDownloadAvailable(record.nativeDownloadJob) {
			manager.jobs[record.ID] = record
			continue
		}
		switch record.State {
		case "removing":
			if err := os.RemoveAll(manager.jobDirectory(record.nativeDownloadJob)); err != nil {
				return err
			}
			continue
		case "downloading", "queued":
			record.State = "paused"
			record.Error = "上次下载已暂停，点击继续"
		case "paused", "failed", "completed":
		default:
			continue
		}
		manager.jobs[record.ID] = record
	}
	return nil
}

func nativeDownloadWrite(path string, data []byte) error {
	file, err := os.CreateTemp(filepath.Dir(path), ".download-write-")
	if err != nil {
		return err
	}
	temporary := file.Name()
	defer os.Remove(temporary)
	if err = file.Chmod(0600); err == nil {
		_, err = file.Write(data)
	}
	if err == nil {
		err = file.Sync()
	}
	closeErr := file.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(temporary, path)
}

func (manager *nativeDownloads) saveLocked() error {
	if manager.loadErr != nil {
		return manager.loadErr
	}
	records := make([]nativeDownloadRecord, 0, len(manager.jobs))
	for _, job := range manager.jobs {
		records = append(records, *job)
	}
	sort.Slice(records, func(i, j int) bool { return records[i].Created < records[j].Created })
	data, err := json.Marshal(records)
	if err != nil {
		return err
	}
	if len(data) > 32<<20 {
		return errors.New("下载记录超过保存上限，原索引已保留")
	}
	if err = nativeDownloadWrite(filepath.Join(manager.root, "index.json"), data); err != nil {
		return errors.New("保存下载记录失败，请检查剩余存储空间")
	}
	manager.lastSaved = time.Now()
	return nil
}

func (manager *nativeDownloads) snapshot() ([]nativeDownloadJob, error) {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.loadErr != nil {
		return nil, manager.loadErr
	}
	jobs := make([]nativeDownloadJob, 0, len(manager.jobs))
	for _, record := range manager.jobs {
		if nativeDownloadAvailable(record.nativeDownloadJob) {
			jobs = append(jobs, record.nativeDownloadJob)
		}
	}
	sort.Slice(jobs, func(i, j int) bool {
		if jobs[i].Created == jobs[j].Created {
			return jobs[i].Index < jobs[j].Index
		}
		return jobs[i].Created > jobs[j].Created
	})
	return jobs, nil
}

func (manager *nativeDownloads) enqueue(input nativeInput) (int, error) {
	return manager.enqueueContext(context.Background(), input)
}
