package core

import (
	"os"
	"reflect"
	"testing"
)

func TestNormalizeHosts(t *testing.T) {
	got := normalizeHosts([]string{
		"API.Example.COM", " api.example.com ", "", "bad/host", "b.example.com", "b.example.com",
	})
	want := []string{"api.example.com", "b.example.com"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("normalizeHosts = %v, 期望 %v", got, want)
	}
}

func TestDataDirFromModuleDir(t *testing.T) {
	cases := map[string]string{
		"/data/modules/hongguo":                  "/data",
		"/data/modules/hongguo/versions/1.2.3":   "/data",
		"/data/modules/hongguo/versions/1.2.3/x": "/data",
	}
	for input, want := range cases {
		if got := dataDirFromModuleDir(input); got != want {
			t.Errorf("dataDirFromModuleDir(%q) = %q, 期望 %q", input, got, want)
		}
	}
}

func TestDynamicHostsPersistence(t *testing.T) {
	dataDir := t.TempDir()
	id := "yeguo"

	// 初始为空。
	entry := loadDynamicHosts(dataDir, id)
	if len(entry.Active) != 0 {
		t.Fatal("初始应无生效域名")
	}

	// 注册发现池与生效域名。
	entry = loadDynamicHosts(dataDir, id)
	entry.Discovered = normalizeHosts([]string{"analyze.buxefaex.cc", "ability.buxefaex.cc"})
	entry.Active = normalizeHosts([]string{"analyze.buxefaex.cc"})
	if err := persistDynamicHosts(dataDir, id, entry); err != nil {
		t.Fatal(err)
	}
	// 清内存模拟重启。
	dynamicHostsStore.Lock()
	delete(dynamicHostsStore.byModule, id)
	dynamicHostsStore.Unlock()

	restored := loadDynamicHosts(dataDir, id)
	if !reflect.DeepEqual(restored.Active, []string{"analyze.buxefaex.cc"}) {
		t.Fatalf("重启后生效域名丢失：%v", restored.Active)
	}
	if len(restored.Discovered) != 2 {
		t.Fatalf("重启后发现池丢失：%v", restored.Discovered)
	}

	// 卸载清理。
	DropDynamicHosts(dataDir, id)
	if _, err := os.Stat(dynamicHostsFile(dataDir, id)); !os.IsNotExist(err) {
		t.Fatal("卸载后动态域名文件应删除")
	}
}
