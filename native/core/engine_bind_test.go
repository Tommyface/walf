package core

import (
	"context"
	"testing"
)

// host 能力的反射桥必须让「字符串」与「Uint8Array」两种入参给出同一个结果。
//
// 这是引擎无关化最容易出错的一处：goja 自己把字符串映射到 []byte 会直接抛
// "could not convert ... to core.jsBytes"，而模块一直允许传字符串。所以桥
// 接管参数转换，并且必须有测试盯着两种形态等价。
//
// 这两个用例是变异测试过的：把 module_host.go 里的 bindMembers 注释掉，
// TestHostBridgeBytesAndStringAgree 与 TestHostParseAndCryptoNamespaces 会同时红。
func TestHostBridgeBytesAndStringAgree(t *testing.T) {
	manifest := moduleManifest{
		ID: "bridge-bytes", Name: "字节桥", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false),
	}
	code := []byte(`
module.exports.catalogPage = function() {
	const text = "站点签名-abc";
	const fromText = host.md5(text);
	const fromBytes = host.md5(host.bytes(text));
	let equal = fromText.length === fromBytes.length;
	for (let index = 0; index < fromText.length; index++) {
		if (fromText[index] !== fromBytes[index]) { equal = false; }
	}
	return {
		items: [{
			id: host.hexEncode(fromText),
			title: [
				equal ? "same" : "diff",
				Object.prototype.toString.call(fromText),
				host.base64Encode("hello"),
				host.utf8Decode(host.utf8Encode("中文")),
				host.hexEncode(host.hexDecode("00ff")),
				String(host.hkdfSha256("secret", "salt", "info", 16).length)
			].join("|")
		}],
		hasMore: true
	};
};
`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}
	var result struct {
		Items []struct {
			ID    string `json:"id"`
			Title string `json:"title"`
		} `json:"items"`
		HasMore bool `json:"hasMore"`
	}
	if err := provider.call(context.Background(), "catalogPage", &result, map[string]any{"page": 1}); err != nil {
		t.Fatalf("字节桥调用失败：%v", err)
	}
	if len(result.Items) != 1 {
		t.Fatalf("条目数 %d，期望 1", len(result.Items))
	}
	// 长度是 32 而不是 0，说明字节桥把字符串正确取成了字节而不是空切片。
	if len(result.Items[0].ID) != 32 {
		t.Fatalf("md5 十六进制长度 %d，期望 32（说明入参被当成空切片）", len(result.Items[0].ID))
	}
	want := "same|[object Uint8Array]|aGVsbG8=|中文|00ff|16"
	if result.Items[0].Title != want {
		t.Fatalf("桥结果 %q，期望 %q", result.Items[0].Title, want)
	}
}

// parseUrl 的返回值是手挂对象而非 map：键顺序必须与改造前一致。
// 模块若用 Object.keys 取字段，顺序变化就是行为变化。
func TestHostParseUrlKeepsOrderAndNestedParams(t *testing.T) {
	manifest := moduleManifest{
		ID: "bridge-url", Name: "地址解析", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false),
	}
	code := []byte(`
module.exports.catalogPage = function() {
	const parsed = host.parseUrl("https://a.example:8443/p/q?x=1&y=2#frag");
	return {
		items: [{ id: Object.keys(parsed).join(","), title: [
			parsed.hostname, parsed.port, parsed.pathname,
			parsed.searchParams.x, parsed.searchParams.y, parsed.hash
		].join("|") }],
		hasMore: parsed.userInfo === false
	};
};
`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}
	var result struct {
		Items []struct {
			ID    string `json:"id"`
			Title string `json:"title"`
		} `json:"items"`
		HasMore bool `json:"hasMore"`
	}
	if err := provider.call(context.Background(), "catalogPage", &result, map[string]any{"page": 1}); err != nil {
		t.Fatalf("parseUrl 调用失败：%v", err)
	}
	wantKeys := "href,protocol,hostname,host,port,userInfo,query,path,pathname,search,hash,searchParams"
	if result.Items[0].ID != wantKeys {
		t.Fatalf("键顺序 %q，期望 %q", result.Items[0].ID, wantKeys)
	}
	if want := "a.example|8443|/p/q|1|2|frag"; result.Items[0].Title != want {
		t.Fatalf("字段值 %q，期望 %q", result.Items[0].Title, want)
	}
	if !result.HasMore {
		t.Fatal("userInfo 应为 false")
	}
}

// parseHtml 的树要能被模块按 tag/attrs/children/text 走通，且文本节点的
// tag 是 undefined 而非 null（模块常写 node.tag === undefined 判断）。
func TestHostParseHtmlTreeShape(t *testing.T) {
	manifest := moduleManifest{
		ID: "bridge-html", Name: "网页树", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false),
	}
	code := []byte(`
function find(node, tag) {
	if (node.tag === tag) { return node; }
	const children = node.children || [];
	for (let index = 0; index < children.length; index++) {
		const hit = find(children[index], tag);
		if (hit) { return hit; }
	}
	return null;
}
module.exports.catalogPage = function() {
	const doc = host.parseHtml('<div class="box"><a href="/x">链接</a><span>文本</span></div>');
	const div = find(doc, "div");
	const link = find(doc, "a");
	const span = find(doc, "span");
	const text = link.children[0];
	return {
		items: [{ id: div.attrs.class, title: [link.attrs.href, text.text, text.tag === undefined ? "undef" : "other", span.children[0].text].join("|") }],
		hasMore: div.attrs.type === ""
	};
};
`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}
	var result struct {
		Items []struct {
			ID    string `json:"id"`
			Title string `json:"title"`
		} `json:"items"`
		HasMore bool `json:"hasMore"`
	}
	if err := provider.call(context.Background(), "catalogPage", &result, map[string]any{"page": 1}); err != nil {
		t.Fatalf("parseHtml 调用失败：%v", err)
	}
	if result.Items[0].ID != "box" {
		t.Fatalf("class %q，期望 box", result.Items[0].ID)
	}
	if want := "/x|链接|undef|文本"; result.Items[0].Title != want {
		t.Fatalf("树内容 %q，期望 %q", result.Items[0].Title, want)
	}
	if !result.HasMore {
		t.Fatal("attrs.type 缺失时应补空字符串")
	}
}

// exclusive 走引擎特例：原样转发 this 之后的全部实参。
func TestHostExclusiveForwardsArguments(t *testing.T) {
	manifest := moduleManifest{
		ID: "bridge-exclusive", Name: "串行调用", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false),
	}
	code := []byte(`
module.exports.catalogPage = function() {
	const total = host.exclusive(function(a, b, c) { return a + b + c; }, 3, 4, 5);
	host.console.log("bridge", 1, true);
	return { items: [{ id: String(total), title: "ok" }], hasMore: total === 12 };
};
`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}
	var result struct {
		Items []struct {
			ID    string `json:"id"`
			Title string `json:"title"`
		} `json:"items"`
		HasMore bool `json:"hasMore"`
	}
	if err := provider.call(context.Background(), "catalogPage", &result, map[string]any{"page": 1}); err != nil {
		t.Fatalf("exclusive 调用失败：%v", err)
	}
	if !result.HasMore || result.Items[0].ID != "12" {
		t.Fatalf("exclusive 结果 %+v，期望 12", result)
	}
}
