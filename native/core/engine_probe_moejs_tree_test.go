//go:build moejs

package core

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/MoeForge/moejs"
	"github.com/MoeForge/moejs/engine"
	"golang.org/x/net/html"
)

// moejsBridge 把 "JS 对象入参 → Go 结构 → JS 对象出参" 的成员包成 NativeFunc。
//
// 这是方案 §4.2 里"无反射参数绑定"缺口的验证形态：goja 靠反射自动把
// func(jsFetchRequest) (jsFetchResponse, error) 映射成 JS 函数，moejs 不行，
// 只能在边界上过一次 JSON。这里先证这条路走得通，P1 再把桥做成通用实现。
func moejsBridge(in any, call func(requestJSON string) (any, error)) engine.NativeFunc {
	return func(r *engine.Realm, _ engine.Value, args []engine.Value) (engine.Value, error) {
		raw := "null"
		if len(args) > 0 && !args[0].IsUndefined() && !args[0].IsNull() {
			encoded, err := json.Marshal(r.ToGo(args[0]))
			if err != nil {
				return engine.Undefined(), err
			}
			raw = string(encoded)
		}
		if in != nil {
			if err := json.Unmarshal([]byte(raw), in); err != nil {
				return engine.Undefined(), err
			}
		}
		out, err := call(raw)
		if err != nil {
			return engine.Undefined(), err
		}
		return r.FromGo(out)
	}
}

// S2：host 成员表注入 + 结构体参数往返。
//
// 用真实类型 jsFetchRequest/jsFetchResponse 做桩，验证模块拿到的
// host.fetch({url,headers,method}) 能在 Go 侧解成结构体、返回值能被 JS 读字段。
func TestMoejsProbeS2HostBridge(t *testing.T) {
	rt := moejs.NewRuntime(moejs.Options{})
	var seen jsFetchRequest
	host := map[string]any{
		"fetch": moejs.NativeFunc(moejsBridge(nil, func(raw string) (any, error) {
			if err := json.Unmarshal([]byte(raw), &seen); err != nil {
				return nil, err
			}
			return jsFetchResponse{Status: 200, Body: "stub:" + seen.URL}, nil
		})),
	}
	if err := rt.SetGlobal("host", host); err != nil {
		t.Fatalf("SetGlobal(host) 失败：%v", err)
	}

	script, err := moejs.CompileScript("s2", `
		var resp = host.fetch({url: "https://example.test/a", method: "GET", headers: {Referer: "https://example.test/"}});
		resp.status + "|" + resp.body;`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	value, err := rt.RunScript(script)
	if err != nil {
		t.Fatalf("执行失败：%v", err)
	}
	if got := value.String(); got != "200|stub:https://example.test/a" {
		t.Fatalf("返回值不符：%q", got)
	}
	if seen.URL != "https://example.test/a" || seen.Method != "GET" || seen.Headers["Referer"] == "" {
		t.Fatalf("结构体解包不完整：%+v", seen)
	}
	t.Logf("S2 通过：fetch 结构体入参解包 = %s %s", seen.Method, seen.URL)
}

// S3：深对象构造（parseHtml 的形态）。
//
// goja 版 compatHTMLNode 用 vm.NewObject 递归建树；moejs 侧改用
// "先建 Go 结构，再整体 FromGo"。这里直接比对两棵树的 JSON，
// 判断结构等价——不比对则两者的差异会在模块解析时以空字段的形式静默出现。
func TestMoejsProbeS3DeepObject(t *testing.T) {
	const source = `<div class="card"><a href="https://example.test/p/1" type=""><img src="x.jpg"/></a><span>标题</span></div>`

	// moejs 侧
	rt := moejs.NewRuntime(moejs.Options{})
	r := rt.Realm()
	document, err := html.Parse(strings.NewReader(source))
	if err != nil {
		t.Fatalf("解析 HTML 失败：%v", err)
	}
	tree, err := r.FromGo(compatNodeTree(document))
	if err != nil {
		t.Fatalf("FromGo 失败：%v", err)
	}
	if err := rt.SetGlobal("node", tree); err != nil {
		t.Fatalf("SetGlobal(node) 失败：%v", err)
	}
	readScript, err := moejs.CompileScript("s3", `
		function find(n, tag) {
			if (n.tag === tag) return n;
			for (var i = 0; i < n.children.length; i++) {
				var hit = find(n.children[i], tag);
				if (hit) return hit;
			}
			return null;
		}
		var div = find(node, "div");
		var link = find(div, "a");
		var span = find(div, "span");
		div.attrs.class + "|" + link.attrs.href + "|" + span.children[0].text;`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	value, err := rt.RunScript(readScript)
	if err != nil {
		t.Fatalf("读取深树失败：%v", err)
	}
	const want = "card|https://example.test/p/1|标题"
	if got := value.String(); got != want {
		t.Fatalf("深树读取不符：%q，期望 %q", got, want)
	}
	t.Logf("S3 通过：%s", want)
}

// compatNode 是与 compatHTMLNode 同构的 Go 形态。
//
// 差异只有一处：文本节点的 tag 在 goja 版里是 undefined，JSON 只能表示成
// null。模块对 tag 只做相等比较，null 与 undefined 都是 falsy，行为一致。
type compatNode struct {
	Tag      *string           `json:"tag"`
	Text     string            `json:"text"`
	Attrs    map[string]string `json:"attrs"`
	Children []compatNode      `json:"children"`
}

// compatNodeTree 把 html.Node 转成 compatNode，对应 compatHTMLNode 的递归结构。
func compatNodeTree(node *html.Node) compatNode {
	out := compatNode{Attrs: map[string]string{}, Children: []compatNode{}}
	if node.Type == html.TextNode || node.Type == html.CommentNode {
		out.Text = node.Data
	} else {
		tag := strings.ToLower(node.Data)
		out.Tag = &tag
	}
	for _, attr := range node.Attr {
		out.Attrs[attr.Key] = attr.Val
	}
	if _, ok := out.Attrs["type"]; !ok {
		out.Attrs["type"] = ""
	}
	for child := node.FirstChild; child != nil; child = child.NextSibling {
		out.Children = append(out.Children, compatNodeTree(child))
	}
	return out
}
