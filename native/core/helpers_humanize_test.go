package core

import (
	"errors"
	"fmt"
	"testing"
)

func TestHumanizeSourceError(t *testing.T) {
	cases := []struct{ raw, want string }{
		{"context deadline exceeded", "站点响应超时，稍后重试"},
		{"请求失败：408", "站点响应超时，稍后重试"},
		{"海报请求失败：HTTP 403", "站点开启了访问防护，换网络后重试"},
		{"Just a moment...", "站点开启了访问防护，换网络后重试"},
		{"HTTP 404", "站点已下架该内容"},
		{"请求失败：404", "站点已下架该内容"},
		{"404 Not Found", "站点已下架该内容"},
		{"HTTP 429", "请求过于频繁，稍后重试"},
		{"HTTP 503 Service Unavailable", "站点暂时故障，稍后重试"},
		{"x509: certificate signed by unknown authority", "站点证书异常，换网络后重试"},
		{"Get \"https://huakui.net/\": 资源 huakui.net 连接失败（已尝试备用 DNS 地址）", "域名解析失败，换网络后重试"},
		{"dial tcp 1.2.3.4:443: i/o timeout", "连不上站点，检查网络后重试"},
		{"context canceled", "任务已取消"},
		{"自定义错误", "自定义错误"},
	}
	for _, c := range cases {
		if got := humanizeSourceError(c.raw); got != c.want {
			t.Errorf("%q → %q，期望 %q", c.raw, got, c.want)
		}
	}
}

// TestHumanizeSourceErrorBare404InTitle：剧名或标题里出现 404 不应被误判为
// 「站点已下架」。状态码必须处在 HTTP 状态码语境才算下架。
func TestHumanizeSourceErrorBare404InTitle(t *testing.T) {
	cases := []string{
		"404号房间的秘密",
		"第404期节目更新",
		"剧名：重返404星球",
		"搜索 404 相关内容失败",
	}
	for _, raw := range cases {
		if got := humanizeSourceError(raw); got == "站点已下架该内容" {
			t.Errorf("%q 被误判为「站点已下架该内容」", raw)
		}
	}
}

func TestPublicErrorHumanized(t *testing.T) {
	err := publicError(fmt.Errorf("fetch: %w", errors.New("context deadline exceeded")))
	if got := err.Error(); got != "站点响应超时，稍后重试" {
		t.Fatalf("publicError 文案 = %q", got)
	}
}
