package core

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

const selectFixtureHTML = `<html><body>
<ul class="list">
  <li class="item" data-id="a1"><a href="/d/1">剧集一</a></li>
  <li class="item" data-id="a2"><a href="/d/2">剧集二</a></li>
  <li class="item missing"><span>剧集三</span></li>
</ul>
<h1 class="title">  标题  </h1>
</body></html>`

// F2 七个原语逐一验证，覆盖命中/未命中/参数错误。
func TestModuleSelectPrimitives(t *testing.T) {
	cases := []struct {
		name      string
		selector  string
		primitive string
		arg       string
		want      any
		wantErr   bool
	}{
		{"text", "h1.title", selectText, "", "标题", false},
		{"text 未命中", "h2", selectText, "", "", false},
		{"html", "h1.title", selectHTML, "", "  标题  ", false},
		{"attr", ".item", selectAttr, "data-id", "a1", false},
		{"attr 不存在", ".missing", selectAttr, "data-id", "", false},
		{"attr 缺参数", ".item", selectAttr, "", nil, true},
		{"count", ".item", selectCount, "", 3, false},
		{"exists 命中", ".item", selectExists, "", true, false},
		{"exists 未命中", ".nope", selectExists, "", false, false},
		{"texts", ".item a", selectTexts, "", []string{"剧集一", "剧集二"}, false},
		{"attrs", ".item", selectAttrs, "data-id", []string{"a1", "a2"}, false},
		{"attrs 缺参数", ".item", selectAttrs, "", nil, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := moduleSelect(selectFixtureHTML, tc.selector, tc.primitive, tc.arg)
			if tc.wantErr {
				if err == nil {
					t.Fatalf("期望错误，实际得到 %v", got)
				}
				return
			}
			if err != nil {
				t.Fatalf("意外错误: %v", err)
			}
			if !reflect.DeepEqual(got, tc.want) {
				t.Fatalf("得到 %#v，期望 %#v", got, tc.want)
			}
		})
	}
}

func TestModuleSelectRejectsBadInput(t *testing.T) {
	if _, err := moduleSelect(selectFixtureHTML, ".item", "bogus", ""); err == nil {
		t.Fatal("未知原语应报错")
	}
	if _, err := moduleSelect(selectFixtureHTML, "", selectText, ""); err == nil {
		t.Fatal("空选择器应报错")
	}
}

// rules.json 校验：合法文件通过；非法原语、attr 缺 arg、空 rules 被拒。
func TestValidateSelectRules(t *testing.T) {
	valid := selectRulesFile{
		Version: 1, Source: "example",
		Rules: map[string]selectRule{
			"title": {Selector: "h1", Primitive: selectText},
			"url":   {Selector: "a", Primitive: selectAttr, Arg: "href"},
		},
	}
	if err := validateSelectRules(valid); err != nil {
		t.Fatalf("合法规则被拒: %v", err)
	}
	badPrimitive := valid
	badPrimitive.Rules = map[string]selectRule{"x": {Selector: "a", Primitive: "nope"}}
	if err := validateSelectRules(badPrimitive); err == nil {
		t.Fatal("未知原语应被拒")
	}
	missingArg := valid
	missingArg.Rules = map[string]selectRule{"x": {Selector: "a", Primitive: selectAttr}}
	if err := validateSelectRules(missingArg); err == nil {
		t.Fatal("attr 缺 arg 应被拒")
	}
	empty := selectRulesFile{Version: 1, Source: "example", Rules: map[string]selectRule{}}
	if err := validateSelectRules(empty); err == nil {
		t.Fatal("空 rules 应被拒")
	}
}

// loadSelectRules 从磁盘读真实 JSON，供工具链热加载路径使用。
func TestLoadSelectRules(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "rules.json")
	content := `{"version":1,"source":"demo","rules":{"t":{"selector":"h1","primitive":"text"}}}`
	if err := os.WriteFile(path, []byte(content), 0600); err != nil {
		t.Fatal(err)
	}
	file, err := loadSelectRules(path)
	if err != nil {
		t.Fatalf("加载失败: %v", err)
	}
	if file.Rules["t"].Primitive != selectText || file.Rules["t"].Selector != "h1" {
		t.Fatalf("规则解析不符: %+v", file.Rules)
	}
}

// 宿主注入实测：main.js 用一行 host.select 取标题，验证端到端可用。
func TestHostSelectInjected(t *testing.T) {
	manifest := moduleManifest{
		ID: "host-select", Name: "选择器", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false),
	}
	code := []byte(`
module.exports.catalogPage = function() {
	const html = '<ul><li class="item" data-id="x1">A</li><li class="item" data-id="x2">B</li></ul>';
	return {
		title: host.select('<h1 class="t"> Hi </h1>', 'h1.t', 'text'),
		count: host.select(html, '.item', 'count'),
		ids: host.select(html, '.item', 'attrs', 'data-id'),
		hasMore: host.select(html, '.item', 'exists')
	};
};
`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}
	var result struct {
		Title   string   `json:"title"`
		Count   int      `json:"count"`
		IDs     []string `json:"ids"`
		HasMore bool     `json:"hasMore"`
	}
	if err := provider.call(context.Background(), "catalogPage", &result); err != nil {
		t.Fatalf("host.select 调用失败: %v", err)
	}
	if result.Title != "Hi" || result.Count != 2 || !reflect.DeepEqual(result.IDs, []string{"x1", "x2"}) || !result.HasMore {
		t.Fatalf("host.select 结果不符: %+v", result)
	}
}

// withTestEngine 临时装载一个空 engine，让 nativeDispatch 通过就绪检查；
// select action 本身不碰 engine 数据，只是复用分发入口。
func withTestEngine(t *testing.T) {
	t.Helper()
	engine := &nativeEngine{
		directory:     t.TempDir(),
		catalogs:      map[string][]nativeDrama{},
		catalogStates: map[string]nativeCatalogState{},
	}
	nativeState.Lock()
	previous := nativeState.engine
	nativeState.engine = engine
	nativeState.Unlock()
	t.Cleanup(func() {
		nativeState.Lock()
		nativeState.engine = previous
		nativeState.Unlock()
	})
}

// F3 native 路径：parse_cli.dart 经 DuanjuRequest 发的 select action，
// 在 Go 侧由 nativeDispatch 处理。验证端到端 action 可用。
func TestNativeDispatchSelectAction(t *testing.T) {
	withTestEngine(t)
	raw := json.RawMessage(`{"html":"<h1 class=t>Hi</h1><p class=item>A</p><p class=item>B</p>","selector":".item","primitive":"count"}`)
	got, err := nativeDispatch(nativeInput{Action: "select", Select: raw})
	if err != nil {
		t.Fatalf("select action 失败: %v", err)
	}
	result, ok := got.(map[string]any)
	if !ok || result["value"] != 2 {
		t.Fatalf("select action 结果不符: %#v", got)
	}
}

// select action 支持从 rules.json 按规则名解析（热更新改 JSON 即可）。
func TestNativeDispatchSelectFromRules(t *testing.T) {
	withTestEngine(t)
	dir := t.TempDir()
	path := filepath.Join(dir, "rules.json")
	content := `{"version":1,"source":"demo","rules":{"titles":{"selector":"h1","primitive":"texts"}}}`
	if err := os.WriteFile(path, []byte(content), 0600); err != nil {
		t.Fatal(err)
	}
	raw, _ := json.Marshal(map[string]any{
		"html": `<h1>A</h1><h1>B</h1>`, "rulesPath": path, "ruleName": "titles",
	})
	got, err := nativeDispatch(nativeInput{Action: "select", Select: json.RawMessage(raw)})
	if err != nil {
		t.Fatalf("rules select 失败: %v", err)
	}
	result := got.(map[string]any)
	list, ok := result["value"].([]string)
	if !ok || !reflect.DeepEqual(list, []string{"A", "B"}) {
		t.Fatalf("rules select 结果不符: %#v", result["value"])
	}
}

func TestNativeDispatchSelectBadRequest(t *testing.T) {
	withTestEngine(t)
	if _, err := nativeDispatch(nativeInput{Action: "select"}); err == nil {
		t.Fatal("空 select 请求应报错")
	}
}

// O1 选择器外置：moduleSelectRule 从模块目录的 rules.json 按规则名解析。
// 覆盖命中、rules.json 缺失、无此规则名、空目录四种情况。
func TestModuleSelectRule(t *testing.T) {
	dir := t.TempDir()
	content := `{"version":1,"source":"demo","rules":{
		"titles":{"selector":".item a","primitive":"texts"},
		"firstID":{"selector":".item","primitive":"attr","arg":"data-id"}
	}}`
	if err := os.WriteFile(filepath.Join(dir, moduleRulesFile), []byte(content), 0600); err != nil {
		t.Fatal(err)
	}

	t.Run("按规则名解析 texts", func(t *testing.T) {
		got, err := moduleSelectRule(dir, selectFixtureHTML, "titles")
		if err != nil {
			t.Fatalf("意外错误: %v", err)
		}
		if !reflect.DeepEqual(got, []string{"剧集一", "剧集二"}) {
			t.Fatalf("结果不符: %#v", got)
		}
	})

	t.Run("按规则名解析 attr", func(t *testing.T) {
		got, err := moduleSelectRule(dir, selectFixtureHTML, "firstID")
		if err != nil {
			t.Fatalf("意外错误: %v", err)
		}
		if got != "a1" {
			t.Fatalf("结果不符: %#v", got)
		}
	})

	t.Run("无此规则名报错", func(t *testing.T) {
		if _, err := moduleSelectRule(dir, selectFixtureHTML, "nope"); err == nil {
			t.Fatal("不存在的规则名应报错")
		}
	})

	t.Run("空规则名报错", func(t *testing.T) {
		if _, err := moduleSelectRule(dir, selectFixtureHTML, "  "); err == nil {
			t.Fatal("空规则名应报错")
		}
	})

	t.Run("rules.json 缺失报错", func(t *testing.T) {
		if _, err := moduleSelectRule(t.TempDir(), selectFixtureHTML, "titles"); err == nil {
			t.Fatal("缺少 rules.json 应报错")
		}
	})

	t.Run("空模块目录报错", func(t *testing.T) {
		if _, err := moduleSelectRule("", selectFixtureHTML, "titles"); err == nil {
			t.Fatal("空目录应报错")
		}
	})
}

// 热更新：改 rules.json 后无需重新加载模块即可生效（每次读盘）。
func TestModuleSelectRuleHotReload(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, moduleRulesFile)
	if err := os.WriteFile(path, []byte(`{"version":1,"source":"demo","rules":{"t":{"selector":"h1.title","primitive":"text"}}}`), 0600); err != nil {
		t.Fatal(err)
	}
	got, err := moduleSelectRule(dir, selectFixtureHTML, "t")
	if err != nil || got != "标题" {
		t.Fatalf("首次解析不符: %#v, %v", got, err)
	}
	// 改选择器后立刻生效，不需要重新构造模块。
	if err := os.WriteFile(path, []byte(`{"version":1,"source":"demo","rules":{"t":{"selector":".item a","primitive":"count"}}}`), 0600); err != nil {
		t.Fatal(err)
	}
	got, err = moduleSelectRule(dir, selectFixtureHTML, "t")
	if err != nil || got != 2 {
		t.Fatalf("热更新后解析不符: %#v, %v", got, err)
	}
}

// 宿主注入实测：main.js 用 host.selectRule 按规则名取数，验证模块运行时
// 能读到本模块目录下的 rules.json（O1 端到端）。
func TestHostSelectRuleInjected(t *testing.T) {
	manifest := moduleManifest{
		ID: "host-select-rule", Name: "外置规则", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false),
	}
	code := []byte(`
module.exports.catalogPage = function() {
	const html = '<h1 class="t"> Hi </h1><p class="item">A</p><p class="item">B</p>';
	return {
		title: host.selectRule(html, 'title'),
		count: host.selectRule(html, 'count')
	};
};
`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}
	// newTestJSProvider 不带目录，这里补上模块目录并写入 rules.json。
	dir := t.TempDir()
	provider.module.dir = dir
	content := `{"version":1,"source":"host-select-rule","rules":{
		"title":{"selector":"h1.t","primitive":"text"},
		"count":{"selector":".item","primitive":"count"}
	}}`
	if err := os.WriteFile(filepath.Join(dir, moduleRulesFile), []byte(content), 0600); err != nil {
		t.Fatal(err)
	}
	var result struct {
		Title string `json:"title"`
		Count int    `json:"count"`
	}
	if err := provider.call(context.Background(), "catalogPage", &result); err != nil {
		t.Fatalf("host.selectRule 调用失败: %v", err)
	}
	if result.Title != "Hi" || result.Count != 2 {
		t.Fatalf("host.selectRule 结果不符: %+v", result)
	}
}
