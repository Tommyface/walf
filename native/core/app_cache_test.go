package core

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"encoding/json"
	"fmt"
	"image"
	"image/png"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"sync/atomic"
	"testing"
	"time"
)

func syntheticNativeCover(t *testing.T) ([]byte, []byte) {
	t.Helper()
	var buffer bytes.Buffer
	if err := png.Encode(&buffer, image.NewNRGBA(image.Rect(0, 0, 2, 3))); err != nil {
		t.Fatal(err)
	}
	plain := buffer.Bytes()
	block, err := aes.NewCipher([]byte("f5d965df75336270"))
	if err != nil {
		t.Fatal(err)
	}
	padded := pkcs7Pad(append([]byte(nil), plain...), block.BlockSize())
	encrypted := make([]byte, len(padded))
	cipher.NewCBCEncrypter(block, []byte("97b60394abc2fbe1")).CryptBlocks(encrypted, padded)
	return plain, encrypted
}

func TestNativeCoverFormatsFailuresAndOfflineFallback(t *testing.T) {
	plain, encrypted := syntheticNativeCover(t)
	xor := append([]byte(nil), plain...)
	key := []byte("2019ysapp7527")
	for index := 0; index < min(100, len(xor)); index++ {
		xor[index] ^= key[index%len(key)]
	}
	for name, data := range map[string][]byte{"plain": plain, "aes": encrypted, "header": xor} {
		t.Run(name, func(t *testing.T) {
			if !bytes.Equal(nativeDecodeCover(data), plain) {
				t.Fatal("image was decoded incorrectly")
			}
		})
	}
	if nativeIsCoverImage(nativeDecodeCover([]byte("<html>verification required</html>"))) {
		t.Fatal("HTML was accepted as a cover")
	}
	var calls atomic.Int32
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch calls.Add(1) {
		case 1:
			w.Write([]byte("<html>verification required</html>"))
		case 2:
			w.Write(plain)
		default:
			w.WriteHeader(http.StatusServiceUnavailable)
		}
	}))
	defer upstream.Close()
	directory := t.TempDir()
	engine, err := newNativeEngine(directory)
	if err != nil {
		t.Fatal(err)
	}
	drama := nativeDrama{ID: "huangguoai:2", Source: "huangguoai", Cover: upstream.URL + "/cover"}
	if _, err := engine.covers.load(context.Background(), drama, false); err == nil || len(engine.covers.entries) != 0 {
		t.Fatal("invalid cover was cached")
	}
	// 负缓存生效：失败后非强制重试会直接返回缓存的错误，需显式 force 才重新联网。
	path, err := engine.covers.load(context.Background(), drama, true)
	if err != nil {
		t.Fatal("cover failure could not be retried", err)
	}
	old := time.Now().Add(-nativeCoverTTL - time.Hour)
	if err := os.Chtimes(path, old, old); err != nil {
		t.Fatal(err)
	}
	restarted, err := newNativeEngine(directory)
	if err != nil {
		t.Fatal(err)
	}
	if cached, err := restarted.covers.load(context.Background(), drama, false); err != nil || cached != path || calls.Load() != 3 {
		t.Fatal("expired image was not retained during a network failure", err, cached, calls.Load())
	}
	if _, err := restarted.covers.load(context.Background(), drama, true); err == nil {
		t.Fatal("forced retry hid an upstream failure behind stale data")
	}
}

func TestNativeCatalogCacheFreshnessPagingAndRefresh(t *testing.T) {
	skipLegacyBuiltin(t)
	var calls atomic.Int32
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		if r.URL.Path != "/api/videos/category/ai-duanju" {
			t.Error("test must only request synthetic catalog metadata", r.URL.Path)
			w.WriteHeader(http.StatusNotFound)
			return
		}
		page, _ := strconv.Atoi(r.URL.Query().Get("page"))
		count := 24
		if page > 1 {
			count = 1
		}
		var rows []map[string]any
		for index := range count {
			rows = append(rows, map[string]any{"id": strconv.Itoa(page*100 + index), "title": fmt.Sprintf("合成剧集%d", page*100+index), "cover": "https://example.test/synthetic-cover"})
		}
		json.NewEncoder(w).Encode(map[string]any{"data": rows})
	}))
	defer upstream.Close()
	directory := t.TempDir()
	open := func() *nativeEngine {
		engine, err := newNativeEngine(directory)
		if err != nil {
			t.Fatal(err)
		}
		engine.downloader.cfg.HuangguoAIURL = upstream.URL
		engine.downloader.limiter = newRequestLimiter(3, 0)
		return engine
	}
	engine := open()
	first, err := engine.nativeCatalog(context.Background(), nativeInput{Source: "huangguoai", Page: 1})
	if err != nil || len(first.Items) != 24 || !first.Fresh || !first.HasMore {
		t.Fatal("first catalog request failed", err, first)
	}
	if _, err := engine.nativeCatalog(context.Background(), nativeInput{Source: "huangguoai", Page: 1}); err != nil || calls.Load() != 1 {
		t.Fatal("fresh catalog caused another request", err, calls.Load())
	}
	if _, err := engine.nativeCatalog(context.Background(), nativeInput{Source: "huangguoai", Page: 2}); err != nil {
		t.Fatal(err)
	}
	engine = open()
	cached := engine.nativeCached("huangguoai")
	if len(cached.Items) != 25 || cached.Page != 2 || cached.HasMore || !cached.Fresh {
		t.Fatal("cached pagination state did not survive a restart", cached)
	}
	if _, err := engine.nativeCatalog(context.Background(), nativeInput{Source: "huangguoai", Page: 1}); err != nil || calls.Load() != 2 {
		t.Fatal("restart bypassed fresh disk cache", err, calls.Load())
	}
	if _, err := engine.nativeCatalog(context.Background(), nativeInput{Source: "huangguoai", Page: 1, Force: true}); err != nil || calls.Load() != 3 {
		t.Fatal("manual refresh reused old data", err, calls.Load())
	}
	state := engine.catalogStates["huangguoai"]
	state.UpdatedAt = time.Now().Add(-nativeCatalogTTL - time.Second)
	engine.catalogStates["huangguoai"] = state
	if engine.nativeCached("huangguoai").Fresh {
		t.Fatal("expired catalog is marked fresh")
	}
	if _, err := engine.nativeCatalog(context.Background(), nativeInput{Source: "huangguoai", Page: 1}); err != nil || calls.Load() != 4 {
		t.Fatal("expired catalog was not updated", err, calls.Load())
	}
}

func TestNativeCatalogCacheMigratesAndKeepsHongguoCursorItems(t *testing.T) {
	skipLegacyBuiltin(t)
	directory := t.TempDir()
	old := nativeDrama{ID: "hongguo:101", Title: "原有合成记录"}
	legacy, _ := json.Marshal(map[string][]nativeDrama{sourceHongguo: {old}})
	if err := os.WriteFile(filepath.Join(directory, "catalogs.json"), legacy, 0600); err != nil {
		t.Fatal(err)
	}
	engine, err := newNativeEngine(directory)
	if err != nil {
		t.Fatal(err)
	}
	if cached := engine.nativeCached(sourceHongguo); len(cached.Items) != 1 || cached.Fresh {
		t.Fatal("legacy data was lost or marked as freshly fetched", cached)
	}
	engine.catalogStates[sourceHongguo] = nativeCatalogState{Page: 4, HasMore: true}
	result := nativeCatalogResult{Items: []nativeDrama{{ID: "hongguo:102", Title: "新的合成记录"}}, Page: 1, HasMore: true}
	engine.saveCatalogCache(sourceHongguo, &result)
	if result.Page != 4 || len(result.Items) != 2 || result.Items[0].ID != "hongguo:102" || result.Items[1].ID != old.ID {
		t.Fatal("refresh lost catalog items preceding the saved feed cursor", result)
	}
	restarted, err := newNativeEngine(directory)
	if err != nil || !restarted.nativeCached(sourceHongguo).Fresh {
		t.Fatal("upgraded cache could not be reopened", err)
	}
}

func TestMergeNativeCatalogDeduplicatesFirst(t *testing.T) {
	first := []nativeDrama{
		{ID: "a", Title: ""},
		{ID: "a", Cover: "cover-a"},
		{ID: "b", Title: "B"},
	}
	second := []nativeDrama{{ID: "b", Description: "desc-b"}, {ID: "c", Title: "C"}}
	merged := mergeNativeCatalog(first, second)
	if len(merged) != 3 {
		t.Fatalf("want 3 items, got %d: %+v", len(merged), merged)
	}
	if merged[0].Cover != "cover-a" {
		t.Fatalf("duplicate ids in first were not merged: %+v", merged[0])
	}
	if merged[1].Description != "desc-b" || merged[2].Title != "C" {
		t.Fatalf("second merge wrong: %+v", merged)
	}
}
