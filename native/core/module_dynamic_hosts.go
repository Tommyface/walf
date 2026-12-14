package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
)

// 模块动态域名：站点的 API 主机可能通过入口页动态发现（如 yeguo 从 script import 里挖 base），
// 这类域名无法写死在 manifest.hosts 里。模块用 setDynamicHosts 注册发现的公网域名，
// 跨调用、跨重启保留；discoveredHosts 是候选池，setDynamicHosts 从中遴选后落盘。
//
// 注意：当前 allowedAddress 是空实现（无域名白名单），这些能力主要用于模块自己共享发现结果；
// 未来接入域名白名单时，dynamicHosts 可作为 manifest.hosts 之外的放行补充。

const dynamicHostsDirName = ".dynamic-hosts"

var dynamicHostsStore = struct {
	sync.Mutex
	byModule map[string]*moduleDynamicHosts
}{byModule: map[string]*moduleDynamicHosts{}}

type moduleDynamicHosts struct {
	Active     []string `json:"active"`
	Discovered []string `json:"discovered"`
}

func dynamicHostsFor(id string) *moduleDynamicHosts {
	id = strings.ToLower(strings.TrimSpace(id))
	dynamicHostsStore.Lock()
	defer dynamicHostsStore.Unlock()
	if entry, ok := dynamicHostsStore.byModule[id]; ok {
		return entry
	}
	entry := &moduleDynamicHosts{}
	dynamicHostsStore.byModule[id] = entry
	return entry
}

func dynamicHostsFile(dataDir, id string) string {
	return filepath.Join(moduleRoot(dataDir), dynamicHostsDirName, strings.ToLower(strings.TrimSpace(id))+".json")
}

// dataDirFromModuleDir 从模块生效目录反推应用数据目录。
// 模块目录形如 <dataDir>/modules/<id> 或 <dataDir>/modules/<id>/versions/<version>，
// 向上逐级找到名为 modules 的目录，其父即 dataDir。
func dataDirFromModuleDir(dir string) string {
	clean := filepath.Clean(dir)
	for {
		if filepath.Base(clean) == "modules" {
			return filepath.Dir(clean)
		}
		parent := filepath.Dir(clean)
		if parent == clean {
			return ""
		}
		clean = parent
	}
}

// loadDynamicHosts 从磁盘恢复到内存；调用方持有 store 锁之外的文件 IO，仅在实例创建时调用。
func loadDynamicHosts(dataDir, id string) *moduleDynamicHosts {
	entry := dynamicHostsFor(id)
	data, err := os.ReadFile(dynamicHostsFile(dataDir, id))
	if err != nil {
		return entry
	}
	var persisted moduleDynamicHosts
	if json.Unmarshal(data, &persisted) != nil {
		return entry
	}
	dynamicHostsStore.Lock()
	entry.Active = normalizeHosts(persisted.Active)
	entry.Discovered = normalizeHosts(persisted.Discovered)
	dynamicHostsStore.Unlock()
	return entry
}

func persistDynamicHosts(dataDir, id string, entry *moduleDynamicHosts) error {
	path := dynamicHostsFile(dataDir, id)
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	data, err := json.Marshal(entry)
	if err != nil {
		return err
	}
	return os.WriteFile(path, data, 0o600)
}

// normalizeHosts 去重、归一化、排序，限制数量防止模块塞入超大列表。
func normalizeHosts(hosts []string) []string {
	seen := map[string]bool{}
	out := make([]string, 0, len(hosts))
	for _, host := range hosts {
		clean := strings.ToLower(strings.TrimSpace(host))
		if clean == "" || seen[clean] || strings.ContainsAny(clean, "/ \t\r\n") {
			continue
		}
		seen[clean] = true
		out = append(out, clean)
		if len(out) >= 128 {
			break
		}
	}
	sort.Strings(out)
	return out
}

// DropDynamicHosts 卸载模块时清理动态域名。
func DropDynamicHosts(dataDir, id string) {
	id = strings.ToLower(strings.TrimSpace(id))
	dynamicHostsStore.Lock()
	delete(dynamicHostsStore.byModule, id)
	dynamicHostsStore.Unlock()
	_ = os.Remove(dynamicHostsFile(dataDir, id))
}
