package core

import (
	"context"
	"net/http"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func shardMeta(bytes int64, saved time.Time) catalogShardMeta {
	return catalogShardMeta{Bytes: bytes, SavedAt: saved}
}

func TestEnforceCatalogShardBudgetEvictsOldest(t *testing.T) {
	dir := t.TempDir()
	now := time.Now()
	shards := map[string]catalogShardMeta{
		"old":    shardMeta(40<<20, now.Add(-72*time.Hour)),
		"middle": shardMeta(40<<20, now.Add(-24*time.Hour)),
		"fresh":  shardMeta(40<<20, now),
	}
	for name := range shards {
		if _, err := writeCatalogShard(dir, catalogShard{Source: name, Items: []nativeDrama{{ID: name + ":1", Source: name, Title: "总裁夫人"}}}); err != nil {
			t.Fatalf("写分片 %s 失败：%v", name, err)
		}
	}
	keep := map[string]bool{"fresh": true}
	remaining, removed := enforceCatalogShardBudget(dir, shards, keep, 80<<20)
	if removed != 1 {
		t.Fatalf("应淘汰 1 个分片，实际 %d", removed)
	}
	if _, ok := remaining["old"]; ok {
		t.Fatal("最旧的分片应被淘汰")
	}
	if _, ok := remaining["fresh"]; !ok {
		t.Fatal("keep 集合里的分片不该被淘汰")
	}
	if _, err := os.Stat(catalogShardPath(dir, "old")); !os.IsNotExist(err) {
		t.Fatal("淘汰的分片文件应被删除")
	}
}

func TestEnforceCatalogShardBudgetKeepsWhenUnderLimit(t *testing.T) {
	dir := t.TempDir()
	shards := map[string]catalogShardMeta{"a": shardMeta(1<<20, time.Now())}
	remaining, removed := enforceCatalogShardBudget(dir, shards, nil, 64<<20)
	if removed != 0 || len(remaining) != 1 {
		t.Fatalf("未超预算不该淘汰：removed=%d remaining=%d", removed, len(remaining))
	}
}

func TestEnforceCatalogShardBudgetPrefersDroppingNonKept(t *testing.T) {
	dir := t.TempDir()
	now := time.Now()
	// keep 里的分片比另一个更旧，但预算只够留一个：应先删不在 keep 里的。
	shards := map[string]catalogShardMeta{
		"kept-old":   shardMeta(40<<20, now.Add(-48*time.Hour)),
		"orphan-new": shardMeta(40<<20, now),
	}
	for name := range shards {
		if _, err := writeCatalogShard(dir, catalogShard{Source: name}); err != nil {
			t.Fatalf("写分片失败：%v", err)
		}
	}
	remaining, removed := enforceCatalogShardBudget(dir, shards, map[string]bool{"kept-old": true}, 40<<20)
	if removed != 1 {
		t.Fatalf("应淘汰 1 个，实际 %d", removed)
	}
	if _, ok := remaining["kept-old"]; !ok {
		t.Fatal("keep 集合优先保留")
	}
	if _, ok := remaining["orphan-new"]; ok {
		t.Fatal("不在 keep 里的分片应被淘汰，即使它更新")
	}
}

func TestColdStartServesFromDiskWithoutNetwork(t *testing.T) {
	dir := t.TempDir()
	writer := &nativeEngine{
		directory:     dir,
		catalogs:      map[string][]nativeDrama{},
		catalogStates: map[string]nativeCatalogState{},
	}
	writer.catalogs["hongguo"] = []nativeDrama{
		{ID: "hongguo:1", Source: "hongguo", SourceID: "1", Title: "总裁夫人", Episodes: 80},
	}
	writer.catalogStates["hongguo"] = nativeCatalogState{Page: 1, UpdatedAt: time.Now()}
	writer.catalogs["huangdou"] = []nativeDrama{
		{ID: "huangdou:2", Source: "huangdou", SourceID: "2", Title: "总裁夫人", Episodes: 60},
	}
	writer.catalogStates["huangdou"] = nativeCatalogState{Page: 1, UpdatedAt: time.Now()}
	writer.mu.Lock()
	err := writer.saveCatalogShards(true)
	writer.mu.Unlock()
	if err != nil {
		t.Fatalf("写分片失败：%v", err)
	}

	transport := &countingTransport{}
	reader := &nativeEngine{
		directory:     dir,
		catalogs:      map[string][]nativeDrama{},
		catalogStates: map[string]nativeCatalogState{},
		downloader:    &Downloader{cfg: defaultConfig(), client: &http.Client{Transport: transport}},
	}
	if !reader.loadCatalogShards() {
		t.Fatal("冷启动应从磁盘分片恢复")
	}
	result, callErr := reader.nativeAggregateCatalog(context.Background(), nativeInput{Mode: "instant", Sources: []string{"hongguo", "huangdou"}})
	if callErr != nil {
		t.Fatalf("instant 不应报错：%v", callErr)
	}
	if !result.Cached || len(result.Items) != 1 {
		t.Fatalf("磁盘恢复后应聚成 1 张卡，得到 cached=%v items=%d", result.Cached, len(result.Items))
	}
	if result.Items[0].SourceCount != 2 {
		t.Fatalf("两个源的同名剧应合并，得到 %d", result.Items[0].SourceCount)
	}
	if got := transport.count(); got != 0 {
		t.Fatalf("冷启动首屏发了 %d 次请求，必须为 0", got)
	}
}

func TestSaveCatalogShardsIndexMatchesFiles(t *testing.T) {
	dir := t.TempDir()
	engine := &nativeEngine{
		directory:     dir,
		catalogs:      map[string][]nativeDrama{"hongguo": {{ID: "hongguo:1", Source: "hongguo", Title: "闪婚总裁大人"}}},
		catalogStates: map[string]nativeCatalogState{"hongguo": {Page: 1, UpdatedAt: time.Now()}},
	}
	engine.mu.Lock()
	err := engine.saveCatalogShards(true)
	engine.mu.Unlock()
	if err != nil {
		t.Fatalf("写分片失败：%v", err)
	}
	index := readCatalogShardIndex(dir)
	if len(index.Shards) != 1 {
		t.Fatalf("索引应有 1 条，得到 %d", len(index.Shards))
	}
	for name := range index.Shards {
		if _, statErr := os.Stat(filepath.Join(catalogShardDir(dir), name+".json")); statErr != nil {
			t.Fatalf("索引里的 %s 没有对应文件：%v", name, statErr)
		}
	}
}
