package core

import (
	"encoding/hex"
	"golang.org/x/net/html"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// 站源模块协议兼容层。
//
// 上游 Xanerix/guoapp 的站源模块使用一组比本项目更宽的 host.* 接口。这里把它们
// 全部映射到本项目既有能力（fetch / 模块私有存储 / 加密原语），不新增网络出口，
// 也不改变 goja 根的五导出契约。模块只是本地 zip 插件，失效时换 zip 即可。
//
// 本文件不出现具体引擎类型：值构造走 engine_value.go 的 jsObject / jsValue，
// 字节入参出参走 jsBytes。四个"必须拿到原始实参列表"的能力（exclusive、
// requestText 等）用 jsCall，属于引擎特例，数量固定。

// jsTextRequest / jsTextResponse 是 fetchText 的文本形态。
// Body 直接以字符串给出；二进制仍走原 host.fetch。
type jsTextRequest struct {
	Method    string            `json:"method"`
	URL       string            `json:"url"`
	Headers   map[string]string `json:"headers"`
	Body      string            `json:"body"`
	TimeoutMS int64             `json:"timeoutMs"`
	Limit     int64             `json:"limit"`
	Referer   string            `json:"referer"`
	UserAgent string            `json:"userAgent"`
	Cookie    string            `json:"cookie"`
}

type jsTextResponse struct {
	Status   int    `json:"status"`
	Body     string `json:"body"`
	URL      string `json:"url,omitempty"`
	FinalURL string `json:"finalUrl,omitempty"`
}

func moduleCompatMembers(p *jsProvider, instance *jsInstance) map[string]any {
	vm := instance.vm
	return map[string]any{
		// fetchText 走原 fetch，再把 Body 原样作为文本返回。
		"fetchText": func(request jsTextRequest) jsTextResponse {
			return moduleFetchText(p, instance, request)
		},
		"preserveIntegers": modulePreserveIntegers,
		"parseUrl": func(raw string) jsValue {
			parsed, err := url.Parse(strings.TrimSpace(raw))
			if err != nil {
				parsed = &url.URL{}
			}
			// 按固定顺序挂键：模块可能用 Object.keys 取字段，顺序变化就是行为变化。
			result := jsNewObject(vm)
			result.Set("href", parsed.String())
			result.Set("protocol", parsed.Scheme)
			result.Set("hostname", parsed.Hostname())
			result.Set("host", parsed.Host)
			result.Set("port", parsed.Port())
			result.Set("userInfo", parsed.User != nil)
			result.Set("query", parsed.RawQuery)
			result.Set("path", parsed.Path)
			result.Set("pathname", parsed.Path)
			result.Set("search", parsed.RawQuery)
			result.Set("hash", parsed.Fragment)
			search := jsNewObject(vm)
			for key, values := range parsed.Query() {
				if len(values) > 0 {
					search.Set(key, values[0])
				}
			}
			result.Set("searchParams", search)
			return result.Value()
		},
		// parseHtml 把 HTML 转成轻量 DOM 树，字段与站源模块期望的 tag/attrs/children/text 对齐。
		"parseHtml": func(text string) jsValue {
			if len(text) > moduleHTMLBytes {
				panic(vm.NewTypeError("网页内容过大"))
			}
			document, err := html.Parse(strings.NewReader(text))
			if err != nil {
				panic(vm.NewTypeError("网页无法解析"))
			}
			return compatHTMLNode(vm, document)
		},
		"resolveUrl": func(base, ref string) (string, error) {
			baseURL, err := url.Parse(base)
			if err != nil {
				return "", err
			}
			refURL, err := url.Parse(ref)
			if err != nil {
				return "", err
			}
			return baseURL.ResolveReference(refURL).String(), nil
		},
		"utf8Encode": func(text string) jsBytes { return jsBytes(text) },
		"utf8Decode": func(data jsBytes) string {
			return strings.ToValidUTF8(string(data), "")
		},
		"toLowerCase": func(text jsValue) string {
			if jsIsNull(text) || jsIsUndefined(text) {
				return ""
			}
			return strings.ToLower(text.String())
		},
		"hexEncode": func(data jsBytes) string {
			return hex.EncodeToString(data)
		},
		"hexDecode": func(text string) (jsBytes, error) {
			data, err := hex.DecodeString(strings.TrimSpace(text))
			if err != nil {
				return nil, err
			}
			return data, nil
		},
		// cacheGet/cacheSet 是 storageGet/storageSet 的别名；TTL 入参单位为毫秒。
		"cacheGet": func(key string) jsValue {
			store := moduleStorageFor(p.module.manifest.ID)
			value, ok := store.Get(key)
			if !ok {
				return jsNull()
			}
			return vm.ToValue(value)
		},
		"cacheSet": func(key string, value jsValue, ttlMS int64) error {
			store := moduleStorageFor(p.module.manifest.ID)
			if value == nil || jsIsNull(value) || jsIsUndefined(value) {
				store.Delete(key)
				return nil
			}
			ttl := time.Duration(ttlMS) * time.Millisecond
			if ttl <= 0 {
				ttl = 30 * time.Minute
			}
			return store.Set(key, value.String(), ttl)
		},
		"loadState": func(key string) jsValue {
			store := moduleStorageFor(p.module.manifest.ID)
			if value, ok := store.Get("state:" + key); ok {
				return vm.ToValue(value)
			}
			return jsNull()
		},
		"saveState": func(key, value string) error {
			return moduleStorageFor(p.module.manifest.ID).Set("state:"+key, value, 0)
		},
		// 播放类模块用 prepareWebMedia / finishMedia 透传 Drama / Task。
		"prepareWebMedia": func(value any) any { return value },
		"finishMedia":     func(value any) any { return value },
		"exclusive": func(call jsCall) jsValue {
			return jsInvoke(vm, call.Argument(0), call.Arguments[1:])
		},
		"sleep": func(ms int64) {
			if ms <= 0 || ms > 5000 || instance.ctx.Err() != nil {
				return
			}
			timer := time.NewTimer(time.Duration(ms) * time.Millisecond)
			defer timer.Stop()
			select {
			case <-timer.C:
			case <-instance.ctx.Done():
			}
		},
		"log": func(args ...jsValue) {
			for _, arg := range args {
				_ = arg
			}
		},
		"console": map[string]any{
			"log": func(args ...jsValue) {
				for _, arg := range args {
					_ = arg
				}
			},
		},
		"preferredSite": func() string { return p.module.manifest.ID },
		"fetchPlaylist": func(request jsTextRequest) jsTextResponse {
			return moduleFetchText(p, instance, request)
		},
	}
}

// moduleFetchText 是 fetchText 与全局 req/http 共用的取文本实现。
func moduleFetchText(p *jsProvider, instance *jsInstance, request jsTextRequest) jsTextResponse {
	headers := map[string]string{}
	for key, value := range request.Headers {
		headers[key] = value
	}
	if request.Referer != "" {
		headers["Referer"] = request.Referer
	}
	if request.UserAgent != "" {
		headers["User-Agent"] = request.UserAgent
	}
	if request.Cookie != "" {
		headers["Cookie"] = request.Cookie
	}
	if request.Method == "" {
		request.Method = "GET"
	}
	native := jsFetchRequest{
		Method: request.Method, URL: request.URL, Headers: headers,
		Body: request.Body, TimeoutMS: request.TimeoutMS, Limit: request.Limit,
		FollowRedirects: true,
	}
	response, err := p.fetch(instance.ctx, native)
	if err != nil {
		return jsTextResponse{Status: 0, Body: "", URL: request.URL}
	}
	return jsTextResponse{Status: response.Status, Body: response.Body, URL: request.URL, FinalURL: request.URL}
}

// installModuleGlobals 注入兼容 FongMi/TVBox 站点脚本的全局符号。
//
// global / window / self 三个别名都指向 globalThis，让浏览器风格的脚本原样可跑；
// req / http 是同步取文本函数，对应 TVBox 的 req(url, options) 契约，返回
// { status, body, content, url, finalUrl }。模块自身定义的同名局部函数会遮蔽全局，
// 不会影响既有模块。
//
// req/http 用 FunctionCall 而非固定形参：options 的字段位置不固定、还带
// headers 这类嵌套对象，固定形参表达不了。这是引擎特例，不参与反射桥。
func installModuleGlobals(vm *jsRuntime, p *jsProvider, instance *jsInstance) {
	global := vm.GlobalObject()
	for _, name := range []string{"global", "window", "self"} {
		if existing := global.Get(name); existing != nil && !jsIsUndefined(existing) {
			continue
		}
		_ = global.DefineDataProperty(name, global, jsFlagTrue, jsFlagTrue, jsFlagTrue)
	}
	requestText := func(call jsCall) jsValue {
		var url, method, body string
		headers := map[string]string{}
		timeout := int64(0)
		for index := 0; index < len(call.Arguments); index++ {
			arg := call.Argument(index)
			if jsIsUndefined(arg) || jsIsNull(arg) {
				continue
			}
			switch index {
			case 0:
				url = arg.String()
			case 1:
				options := arg.ToObject(vm)
				if value := options.Get("method"); value != nil && !jsIsUndefined(value) {
					method = strings.ToUpper(value.String())
				}
				if value := options.Get("body"); value != nil && !jsIsUndefined(value) {
					body = value.String()
				}
				if value := options.Get("timeout"); value != nil && !jsIsUndefined(value) {
					timeout = value.ToInteger()
				}
				if value := options.Get("headers"); value != nil && !jsIsUndefined(value) {
					object := value.ToObject(vm)
					for _, key := range object.Keys() {
						if item := object.Get(key); item != nil && !jsIsUndefined(item) {
							headers[key] = item.String()
						}
					}
				}
				if value := options.Get("referer"); value != nil && !jsIsUndefined(value) {
					headers["Referer"] = value.String()
				}
				if value := options.Get("userAgent"); value != nil && !jsIsUndefined(value) {
					headers["User-Agent"] = value.String()
				}
				if value := options.Get("cookie"); value != nil && !jsIsUndefined(value) {
					headers["Cookie"] = value.String()
				}
			}
		}
		response := moduleFetchText(p, instance, jsTextRequest{
			Method: method, URL: url, Headers: headers, Body: body, TimeoutMS: timeout,
		})
		result := jsNewObject(vm)
		result.Set("status", response.Status)
		result.Set("body", response.Body)
		result.Set("content", response.Body)
		result.Set("url", response.URL)
		result.Set("finalUrl", response.FinalURL)
		return result.Value()
	}
	_ = global.Set("req", requestText)
	_ = global.Set("http", requestText)
}

// compatHTMLNode 把 html.Node 转成站源模块读取的普通对象。
// 只暴露模块用到的 tag / attrs / children / text，不引入外部依赖。
//
// 直接造 JS 对象而不是先造 Go 树再整体转换：4MB 上限的页面转两遍，
// 内存峰值翻倍，而这条路径每次解析都要走。
func compatHTMLNode(vm *jsRuntime, node *html.Node) jsValue {
	return compatHTMLNodeWithParent(vm, node, nil)
}

func compatHTMLNodeWithParent(vm *jsRuntime, node *html.Node, parent jsValue) jsValue {
	object := jsNewObject(vm)
	if node.Type == html.TextNode || node.Type == html.CommentNode {
		object.Set("tag", jsUndefined())
		object.Set("text", node.Data)
	} else {
		object.Set("tag", strings.ToLower(node.Data))
		object.Set("text", "")
	}
	if parent != nil {
		object.Set("parent", parent)
	}
	attrs := jsNewObject(vm)
	for _, attr := range node.Attr {
		attrs.Set(attr.Key, attr.Val)
	}
	// 站源模块直接 htmlAttr(node,"type").toLowerCase()；保证该键永远是字符串。
	if attrs.Get("type") == nil {
		attrs.Set("type", "")
	}
	object.Set("attrs", attrs)
	children := jsNewArray(vm)
	for child := node.FirstChild; child != nil; child = child.NextSibling {
		children.Push(compatHTMLNodeWithParent(vm, child, object.Value()))
	}
	object.Set("children", children)
	return object.Value()
}

func modulePreserveIntegers(text string) string {
	var out strings.Builder
	out.Grow(len(text) + 64)
	inString, escaped := false, false
	for index := 0; index < len(text); {
		char := text[index]
		switch {
		case inString:
			if escaped {
				escaped = false
			} else if char == '\\' {
				escaped = true
			} else if char == '"' {
				inString = false
			}
		case char == '"':
			inString = true
		case char == '-' || char >= '0' && char <= '9':
			end := index + 1
			for end < len(text) && strings.IndexByte("0123456789+-.eE", text[end]) >= 0 {
				end++
			}
			token := text[index:end]
			if value, err := strconv.ParseInt(token, 10, 64); !strings.ContainsAny(token, ".eE+") && (err != nil || value > 1<<53-1 || value < -(1<<53-1)) {
				out.WriteByte('"')
				out.WriteString(token)
				out.WriteByte('"')
			} else {
				out.WriteString(token)
			}
			index = end
			continue
		}
		out.WriteByte(char)
		index++
	}
	return out.String()
}
