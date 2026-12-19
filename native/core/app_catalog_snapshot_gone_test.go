package core

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestCatalogSnapshotGoneIsClassified(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNotFound)
	}))
	defer server.Close()
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := engine.fetchCatalogSnapshotOnce(context.Background(), server.URL+"/index.json", 1024); !errors.Is(err, errCatalogSnapshotGone) {
		t.Fatalf("404 应归为快照已下线：%v", err)
	}
}

func TestCatalogSnapshotMissingStateRoundTrip(t *testing.T) {
	directory := t.TempDir()
	engine, err := newNativeEngine(directory)
	if err != nil {
		t.Fatal(err)
	}
	stamp := time.Now().UTC().Add(-time.Hour).Truncate(time.Second)
	engine.saveCatalogSnapshotState(catalogSnapshotState{MissingAt: stamp})
	restarted, err := newNativeEngine(directory)
	if err != nil {
		t.Fatal(err)
	}
	loaded := restarted.loadCatalogSnapshotState()
	if !loaded.MissingAt.Equal(stamp) {
		t.Fatalf("missingAt 未持久化：%+v", loaded)
	}
}

func TestCatalogSnapshotSkipsDuringCooldown(t *testing.T) {
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	engine.saveCatalogSnapshotState(catalogSnapshotState{MissingAt: time.Now()})
	changed, err := engine.nativeSyncCatalogSnapshot(context.Background(), nil)
	if err != nil || changed {
		t.Fatalf("冷却期内应直接跳过，不发请求：changed=%v err=%v", changed, err)
	}
}
