package core

import (
	"net/url"

	"regexp"

	"strings"
)

var (
	badNameChars = regexp.MustCompile(`[\\/\?%\*:|"<>\x00-\x1f]+`)
	spaceChars   = regexp.MustCompile(`\s+`)
	rePublicURL  = regexp.MustCompile(`(?i)(?:https?|socks5h?)://[^\s"'<>]+`)
	// http404Re 只把「状态码语境下的 404」识别为「站点已下架」，避免剧名、
	// 标题、URL 路径里的裸 404（如「404号房间」「第404期」「搜索 404 相关」）
	// 被误判下架。判定依据是 404 必须处在明确的 HTTP 状态码语境：
	//   - 前置状态词：HTTP 404 / status 404 / code 404 / 失败：404 / 返回 404
	//   - 后置状态词：404 Not Found
	//   - 整段就是状态码：404
	// 不用「前后是空格/标点」这类宽松条件——标题里独立出现的数字也会命中。
	http404Re = regexp.MustCompile(
		`(?i)^(?:.*(?:http|status|code|error|失败|返回|响应)[^\d]{0,8})?\b404\b(?:\s+not\s+found)?\s*$` +
			`|\b404\s+not\s+found\b`,
	)
)

func publicError(err error) error {
	if err == nil {
		return nil
	}
	return redactedError{cause: err}
}

type redactedError struct{ cause error }

func (err redactedError) Error() string {
	return humanizeSourceError(redactErrorString(err.cause.Error()))
}

// humanizeSourceError 把底层英文错误与状态码翻成一句用户能懂的话。
// 界面上原来直接显示 context deadline exceeded / HTTP 403，
// 用户没法判断该重试还是该换网络。
func humanizeSourceError(text string) string {
	trimmed := strings.TrimSpace(text)
	if trimmed == "" {
		return trimmed
	}
	lower := strings.ToLower(trimmed)
	switch {
	case strings.Contains(lower, "context deadline exceeded"),
		strings.Contains(lower, "408"),
		strings.Contains(lower, "timeout awaiting response"):
		return "站点响应超时，稍后重试"
	case strings.Contains(lower, "context canceled"):
		return "任务已取消"
	case strings.Contains(lower, "403"),
		strings.Contains(lower, "just a moment"),
		strings.Contains(lower, "attention required"):
		return "站点开启了访问防护，换网络后重试"
	case http404Re.MatchString(trimmed):
		return "站点已下架该内容"
	case strings.Contains(lower, "429"):
		return "请求过于频繁，稍后重试"
	case strings.Contains(lower, "502"), strings.Contains(lower, "503"), strings.Contains(lower, "504"):
		return "站点暂时故障，稍后重试"
	case strings.Contains(lower, "x509"),
		strings.Contains(lower, "certificate"):
		return "站点证书异常，换网络后重试"
	case strings.Contains(lower, "no such host"),
		strings.Contains(lower, "server misbehaving"),
		strings.Contains(lower, "备用 dns 地址"):
		return "域名解析失败，换网络后重试"
	case strings.Contains(lower, "connection refused"),
		strings.Contains(lower, "connection reset"),
		strings.Contains(lower, "i/o timeout"),
		strings.Contains(lower, "dial tcp"):
		return "连不上站点，检查网络后重试"
	}
	return trimmed
}
func (err redactedError) Unwrap() error { return err.cause }

func redactErrorString(s string) string {
	return rePublicURL.ReplaceAllStringFunc(s, func(raw string) string {
		u, err := url.Parse(raw)
		if err != nil {
			return "[无效 URL 已隐藏]"
		}
		if u.Host == "" {
			return raw
		}
		if u.User != nil {
			u.User = url.User("redacted")
		}
		if u.RawQuery != "" {
			u.RawQuery = "[redacted]"
		}
		if u.Fragment != "" {
			u.Fragment = "redacted"
		}
		return u.String()
	})
}

func truncate(s string, n int) string {
	s = strings.TrimSpace(s)
	r := []rune(s)
	if len(r) <= n {
		return s
	}
	return string(r[:n]) + "..."
}
