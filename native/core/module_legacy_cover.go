package core

import (
	"net/url"
	"sort"
	"strings"
)

// moduleLegacyCoverFor 取该源声明的遗留封面修复规则；未声明返回 nil。
func moduleLegacyCoverFor(source string) *moduleLegacyCover {
	for _, manifest := range ModuleManifests() {
		if manifest.ID == source && manifest.LegacyCover != nil {
			return manifest.LegacyCover
		}
	}
	return nil
}

// repairModuleLegacyCover 按模块声明的规则修复遗留封面地址。
//
// 规则未声明时原样返回——宿主不再替任何源猜测 CDN 域名。
// 相对路径补成绝对地址；命中 StripHosts 的旧 CDN 域名先剥掉再重新拼接。
func repairModuleLegacyCover(source, address string) string {
	rule := moduleLegacyCoverFor(source)
	if rule == nil {
		return address
	}
	trimmed := strings.TrimSpace(address)
	if trimmed == "" {
		return address
	}
	if strings.HasPrefix(trimmed, "//") {
		trimmed = "https:" + trimmed
	}
	parsed, err := url.Parse(trimmed)
	if err != nil || parsed.User != nil {
		return ""
	}
	if parsed.IsAbs() {
		if !validNativeCoverURL(parsed) {
			return ""
		}
		// 命中已下线的 CDN：剥掉 scheme+host，剩余路径重新拼接。
		if !hostInList(parsed.Hostname(), rule.StripHosts) {
			return trimmed
		}
		trimmed = strings.TrimPrefix(parsed.String(), parsed.Scheme+"://"+parsed.Host)
	}
	if strings.Contains(trimmed, "..") || strings.Contains(trimmed, "://") {
		return ""
	}
	path := strings.TrimLeft(trimmed, "/")
	for _, prefix := range sortedPrefixes(rule.PrefixHosts) {
		if strings.HasPrefix(path, prefix) {
			return rule.PrefixHosts[prefix] + path
		}
	}
	if rule.Base == "" {
		return ""
	}
	return rule.Base + path
}

func hostInList(host string, domains []string) bool {
	for _, domain := range domains {
		if hostMatchesDomain(host, domain) {
			return true
		}
	}
	return false
}

// sortedPrefixes 按长度降序返回前缀，保证更具体的前缀先匹配。
func sortedPrefixes(hosts map[string]string) []string {
	prefixes := make([]string, 0, len(hosts))
	for prefix := range hosts {
		prefixes = append(prefixes, prefix)
	}
	sort.Slice(prefixes, func(i, j int) bool {
		if len(prefixes[i]) != len(prefixes[j]) {
			return len(prefixes[i]) > len(prefixes[j])
		}
		return prefixes[i] < prefixes[j]
	})
	return prefixes
}
