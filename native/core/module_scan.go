package core

import (
	"fmt"
	"net/url"
	"regexp"
	"sort"
	"strings"
)

// 模块源码静态扫描：安装/加载时给出风险提示，不阻断。
//
// 为什么是「警告但不阻断」：
// 扫描是静态的，只能看见字面量。模块可以拼接域名、间接取值、把地址藏在
// base64 里——静态扫描看不见这些，但看得见的地方不该放过。直接拒绝安装会
// 误伤存量模块（它们已经能跑），所以只把命中项写进 module.Warnings()，
// 由界面展示给用户判断。
//
// 扫什么、不扫什么，都以实测为准：
//   - goja 默认暴露 eval / Function（实测：present=true），模块可以用它们
//     把逻辑藏进字符串，绕开编译期的导出契约扫描；
//   - jsProvider.allowedAddress 是空实现（module_script.go），模块能 fetch
//     任意域名，manifest.hosts 目前只是「声明」而非「约束」；
//   - require / process / Deno / XMLHttpRequest 等在 goja 里不存在（实测
//     present=false），不构成风险，不扫。
//
// 误报控制：先剥掉注释再匹配，否则一句「// 不要用 eval」就会报警。

var (
	// 动态代码执行。匹配的是「作为全局函数被调用」，排除 host.eval 这类属性访问。
	dynamicCodePattern = regexp.MustCompile(`(?:^|[^\w.$])(?:new\s+)?(eval|Function)\s*\(`)
	// 源码里的地址字面量，只取到主机名部分。
	//
	// 不匹配整条 URL：贪婪的字符类会把紧跟的 JS 语法（`';`、`,`）一起吞进来，
	// url.Parse 就把引号当成了主机名的一部分。主机名本身只含字母数字点与连字符，
	// 匹配到主机名（及可选端口）为止最稳。
	absoluteURLPattern = regexp.MustCompile(`https?://[A-Za-z0-9.\-]+(?::\d+)?`)
)

// stripJSComments 去掉 JS 源码里的行注释与块注释，保留字符串字面量原样。
//
// 必须认字符串：地址字面量（'https://a.com'）里的 `//` 正是要扫的目标，
// 按「见到 // 就截断」处理会把它们全吃掉，域名扫描直接失效。
//
// 局限：正则字面量不识别。`/a\/\/b/` 这类写法里的 `\/` 是转义的，
// 实际会走字符串分支保留下来；真正会误判的是 `/https:\/\//.test(x)` 之外的
// 裸 `//` 正则——极罕见，且只影响扫描精度，不影响模块运行。
func stripJSComments(source string) string {
	var out strings.Builder
	out.Grow(len(source))
	quote := byte(0)
	for index := 0; index < len(source); {
		char := source[index]
		if quote != 0 {
			out.WriteByte(char)
			// 反斜杠转义：下一个字符无论是什么都留在字符串里。
			if char == '\\' && index+1 < len(source) {
				out.WriteByte(source[index+1])
				index += 2
				continue
			}
			if char == quote {
				quote = 0
			}
			index++
			continue
		}
		switch {
		case char == '\'' || char == '"' || char == '`':
			quote = char
			out.WriteByte(char)
			index++
		case strings.HasPrefix(source[index:], "//"):
			for index < len(source) && source[index] != '\n' {
				index++
			}
		case strings.HasPrefix(source[index:], "/*"):
			end := strings.Index(source[index+2:], "*/")
			if end < 0 {
				return out.String()
			}
			index += 2 + end + 2
		default:
			out.WriteByte(char)
			index++
		}
	}
	return out.String()
}

// declaredModuleHosts 返回模块声明的全部域名（小写）。
// hosts 是站点入口，coverHosts 是封面图床，两者都是模块自述的访问范围。
func declaredModuleHosts(manifest moduleManifest) map[string]bool {
	out := map[string]bool{}
	for _, group := range [][]string{manifest.Hosts, manifest.CoverHosts} {
		for _, raw := range group {
			host := normalizeDeclaredHost(raw)
			if host != "" {
				out[host] = true
			}
		}
	}
	return out
}

// normalizeDeclaredHost 把声明项规整成纯主机名。
// hosts 允许写域名或带协议的地址（app_source_probe.go 的 add 会补 https://）。
func normalizeDeclaredHost(raw string) string {
	trimmed := strings.ToLower(strings.TrimSpace(raw))
	if trimmed == "" {
		return ""
	}
	if strings.Contains(trimmed, "://") {
		parsed, err := url.Parse(trimmed)
		if err != nil {
			return ""
		}
		return parsed.Hostname()
	}
	// 去掉可能带的路径与端口。
	if slash := strings.IndexByte(trimmed, '/'); slash >= 0 {
		trimmed = trimmed[:slash]
	}
	if colon := strings.LastIndexByte(trimmed, ':'); colon >= 0 && !strings.Contains(trimmed[colon:], "]") {
		trimmed = trimmed[:colon]
	}
	return trimmed
}

// hostDeclared 判断 host 是否落在声明范围内（相等或为其子域）。
// 与 module_cover_hosts.go 的 moduleCoverPinned 同一语义。
func hostDeclared(host string, declared map[string]bool) bool {
	host = strings.ToLower(strings.TrimSpace(host))
	if host == "" {
		return true // 解析不出主机名的不算越权，交给运行期报错
	}
	if declared[host] {
		return true
	}
	for item := range declared {
		if item != "" && strings.HasSuffix(host, "."+item) {
			return true
		}
	}
	return false
}

// scanModuleSource 扫描模块源码，返回给用户看的风险提示。
//
// 返回值是「提示」不是「错误」：调用方只把它们写进 warnings。
func scanModuleSource(manifest moduleManifest, code []byte) []string {
	source := stripJSComments(string(code))
	warnings := make([]string, 0, 2)

	// 1. 动态代码执行：能绕开编译期的导出契约扫描，把逻辑藏进字符串。
	if found := dynamicCodePattern.FindAllStringSubmatch(source, -1); len(found) > 0 {
		names := map[string]bool{}
		for _, match := range found {
			names[match[1]] = true
		}
		list := make([]string, 0, len(names))
		for name := range names {
			list = append(list, name)
		}
		sort.Strings(list)
		warnings = append(warnings,
			fmt.Sprintf("模块使用了动态代码执行（%s），逻辑无法在安装前审阅", strings.Join(list, "、")))
	}

	// 2. 越权域名：源码里出现的地址不在 manifest 声明范围内。
	// allowedAddress 目前是空实现，不提示就等于默许模块访问任意域名。
	declared := declaredModuleHosts(manifest)
	undeclared := map[string]bool{}
	for _, literal := range absoluteURLPattern.FindAllString(source, -1) {
		parsed, err := url.Parse(literal)
		if err != nil {
			continue
		}
		host := strings.ToLower(parsed.Hostname())
		if host == "" || hostDeclared(host, declared) {
			continue
		}
		undeclared[host] = true
	}
	if len(undeclared) > 0 {
		list := make([]string, 0, len(undeclared))
		for host := range undeclared {
			list = append(list, host)
		}
		sort.Strings(list)
		warnings = append(warnings,
			fmt.Sprintf("模块访问了未在 manifest.hosts / coverHosts 中声明的域名：%s", strings.Join(list, "、")))
	}
	return warnings
}
