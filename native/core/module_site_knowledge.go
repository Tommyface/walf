package core

import (
	"net/url"
	"strings"
)

// 站点知识下沉（A2.1）。
//
// 封面 Referer 特判、CDN 钉 IP 白名单、VIP 资料补齐这三样原先都写死在宿主里
// （app_covers.go / network_dns_addresses.go / app_sources.go / app_metadata.go），
// 按源名常量分支。它们是**站点知识**而非宿主逻辑：宿主不该知道 zdmhyg.cn
// 需要哪个 Referer。下沉为 manifest 字段后由模块自述，宿主只做通用匹配。
//
// 三个读取函数都遵循同一约定：
//   - 只读已安装模块（含 bundledModules）的声明；
//   - 未声明时返回「未命中」，由调用方决定回落行为；
//   - 域名匹配一律「相等或为其子域」，与原 protectedCDNHost 语义一致。

// hostMatchesDomain 判断 host 是否等于 domain 或为其子域。
func hostMatchesDomain(host, domain string) bool {
	host = strings.ToLower(strings.TrimSuffix(strings.TrimSpace(host), "."))
	domain = strings.ToLower(strings.TrimSuffix(strings.TrimSpace(domain), "."))
	if host == "" || domain == "" {
		return false
	}
	return host == domain || strings.HasSuffix(host, "."+domain)
}

// moduleCoverRefererFor 查封面地址应带的 Referer。
//
// 命中规则时返回 (referer, true)；referer 为空表示「用该源 base URL 根路径」。
// 未命中返回 ("", false)，调用方回落到通用行为。
func moduleCoverRefererFor(source, address string) (string, bool) {
	parsed, err := url.Parse(address)
	if err != nil {
		return "", false
	}
	host := parsed.Hostname()
	if host == "" {
		return "", false
	}
	for _, manifest := range ModuleManifests() {
		if manifest.ID != source {
			continue
		}
		for _, rule := range manifest.CoverReferers {
			for _, domain := range rule.Match {
				if hostMatchesDomain(host, domain) {
					return rule.Referer, true
				}
			}
		}
	}
	return "", false
}

// moduleCoverRefererFallbackReferer 是规则命中但未写明 referer 时的取值：
// 用封面地址自身的 scheme+host 根路径。原先 huangdou 分支用的就是这个。
func moduleCoverRefererFallbackReferer(address string) string {
	parsed, err := url.Parse(address)
	if err != nil || parsed.Host == "" {
		return ""
	}
	return parsed.Scheme + "://" + parsed.Host + "/"
}

// moduleProtectedCdn 判断 host 是否被任一已装模块声明为需钉 IP 保护的 CDN。
func moduleProtectedCdn(host string) bool {
	for _, manifest := range ModuleManifests() {
		for _, domain := range manifest.ProtectedCdn {
			if hostMatchesDomain(host, domain) {
				return true
			}
		}
	}
	return false
}

// moduleHasCapability 判断指定源是否声明了某项 capability。
func moduleHasCapability(source, capability string) bool {
	for _, manifest := range ModuleManifests() {
		if manifest.ID != source {
			continue
		}
		for _, item := range manifest.Capabilities {
			if item == capability {
				return true
			}
		}
	}
	return false
}

// moduleVipMetadata 判断该源是否需要补齐 VIP 资料。
// 原先只有 huangdou 走这条路，现在改为读 capability。
func moduleVipMetadata(source string) bool {
	return moduleHasCapability(source, "vipMetadata")
}

// moduleCoverMirrors 查某个封面 host 的互备镜像列表（按声明顺序）。
// 未声明返回 nil，调用方只试原地址。
func moduleCoverMirrors(host string) []string {
	host = strings.ToLower(strings.TrimSuffix(strings.TrimSpace(host), "."))
	if host == "" {
		return nil
	}
	for _, manifest := range ModuleManifests() {
		for declared, mirrors := range manifest.CoverMirrors {
			if hostMatchesDomain(host, declared) {
				return mirrors
			}
		}
	}
	return nil
}
