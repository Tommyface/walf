package core

import (
	"net/url"
	"strings"
)

// hostRule 是一条主机判定：命中即返回该源，顺序即优先级。
type hostRule struct {
	source string
	match  func(host string) bool
}

func hostIs(hosts ...string) func(string) bool {
	return func(host string) bool {
		for _, item := range hosts {
			if host == item {
				return true
			}
		}
		return false
	}
}

func hostHasSuffix(suffixes ...string) func(string) bool {
	return func(host string) bool {
		for _, item := range suffixes {
			if strings.HasSuffix(host, item) {
				return true
			}
		}
		return false
	}
}

func hostIsOrSuffix(hosts []string, suffixes []string) func(string) bool {
	exact := hostIs(hosts...)
	suffix := hostHasSuffix(suffixes...)
	return func(host string) bool { return exact(host) || suffix(host) }
}

// providerHostRules 取代 providerSourceForURL 里的主机判定 switch。
// 表外主机交给远程镜像配置（providerSourceForHost），苹果CMS 镜像库单独一档。
var providerHostRules = []hostRule{
	{sourceHuangguoAI, hostIsOrSuffix(
		[]string{"huangguoai.com", "huangguoai.io"},
		[]string{".ediayikma.cc", ".agdkczeyx.cc"},
	)},
	{sourceHuangguoVideo, hostIs("huangguo.video")},
	{sourceHuangdou, hostIs("tideember.cc", "xqjurgek.top")},
	{sourceHongguo, hostIs("hongguoduanju.com", "www.hongguoduanju.com")},
	{sourceHuangju, hostIs("huangju.net", "www.huangju.net", "api.huangju.net")},
	{sourceYeguo, hostIsOrSuffix(
		[]string{"ygdj7.com", "www.ygdj7.com", "analyze.buxefaex.cc", "delta.ygrwdsgt.cc", "yeguodj.com", "www.yeguodj.com"},
		[]string{".buxefaex.cc", ".fzchosdi.cc"},
	)},
	{sourceDSD, hostIs("dsd.com.se", "www.dsd.com.se")},
	{sourceHanxiaoquan, hostIs("jennyhow.com", "www.jennyhow.com")},
	{sourceDuanju51, duanju51MirrorHost},
	{sourceHema, hostIs("kuaikaw.cn", "www.kuaikaw.cn")},
	{sourceHuakui, hostIs("huakui.net", "www.huakui.net", "huakui1.com", "huakui2.com", "huakui3.com")},
	{sourceHuangguoMain, hostIs("falpius.com", "whmxun.com", "hgdhy11.com")},
	{sourceHuangguoSelected, hostIs("d2teten6pcf3ig.cloudfront.net")},
	{sourceHuangguoWelfare, hostIs("d24dalcptr65cw.cloudfront.net")},
}

// providerSourceForURL 把任意站点地址反查成源 id。
func providerSourceForURL(raw string) string {
	parsed, err := url.Parse(raw)
	if err != nil {
		return ""
	}
	host := strings.ToLower(parsed.Hostname())
	for _, rule := range providerHostRules {
		if rule.match(host) {
			return rule.source
		}
	}
	if maccmsMirrorHost(host) {
		return maccmsSourceForHost(host)
	}
	// 远程镜像配置里登记的备用域名。
	return providerSourceForHost(host)
}
