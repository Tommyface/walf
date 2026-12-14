//go:build moejs

package core

import (
	"testing"

	"github.com/MoeForge/moejs"
	"github.com/MoeForge/moejs/engine"
)

// P2 探针：宿主成员的 struct 返回值在 moejs 下怎么转成 JS 对象。
//
// 现有 host 能力里 fetch/select/reserve 等返回 Go struct，goja 按
// TagFieldNameMapper("json", true) 自动映射字段名。moejs 没有字段映射器，
// 只能靠 FromGo 的 JSON 路径——这条是否按 json tag 走、omitempty 是否生效，
// 直接决定 P2 要不要在适配层手写结构体转换。
func TestMoejsProbeFromGoStruct(t *testing.T) {
	type inner struct {
		Kind string `json:"kind"`
		Tags []string `json:"tags"`
	}
	type response struct {
		Status   int    `json:"status"`
		Body     string `json:"body"`
		URL      string `json:"url,omitempty"`
		FinalURL string `json:"finalUrl,omitempty"`
		Count    int64  `json:"count"`
		Nested   inner  `json:"nested"`
	}
	rt := moejs.NewRuntime(moejs.Options{})
	sample := response{
		Status: 200, Body: "正文", Count: 9007199254740993,
		Nested: inner{Kind: "ok", Tags: []string{"a", "b"}},
	}
	value, err := rt.FromGo(sample)
	if err != nil {
		t.Fatalf("FromGo(struct) 失败：%v", err)
	}
	if err := rt.SetGlobal("sample", value); err != nil {
		t.Fatalf("SetGlobal 失败：%v", err)
	}
	script, err := moejs.CompileScript("p2-struct", `
		JSON.stringify({
			status: sample.status,
			body: sample.body,
			hasURL: "url" in sample,
			url: sample.url,
			hasFinal: "finalUrl" in sample,
			count: String(sample.count),
			kind: sample.nested.kind,
			tags: sample.nested.tags.join(","),
			keys: Object.keys(sample).sort().join(",")
		});`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	out, err := rt.RunScript(script)
	if err != nil {
		t.Fatalf("执行失败：%v", err)
	}
	t.Logf("FromGo(struct) → %s", out.String())
}

// NativeFunc 的返回与错误：宿主函数返回 error 时，JS 侧 catch 到什么文本。
func TestMoejsProbeNativeFuncError(t *testing.T) {
	rt := moejs.NewRuntime(moejs.Options{})
	fail := moejs.NativeFunc(func(_ *engine.Realm, _ engine.Value, _ []engine.Value) (engine.Value, error) {
		return engine.Undefined(), errProbeFailure
	})
	rt.SetGlobal("fail", fail)
	script, err := moejs.CompileScript("p2-err", `
		var message = "";
		try { fail(); } catch (error) { message = String(error && error.message ? error.message : error); }
		message;`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	out, err := rt.RunScript(script)
	t.Logf("NativeFunc error → %q", out.String())
	_ = err
}

var errProbeFailure = probeError("探针失败原因")

type probeError string

func (e probeError) Error() string { return string(e) }

// 编译产物能否跨 Runtime 复用（module.program 在 jsModule 上只编译一次）。
func TestMoejsProbeCompileReuse(t *testing.T) {
	script, err := moejs.CompileScript("p2-reuse", `1 + 41;`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	for round := 0; round < 2; round++ {
		rt := moejs.NewRuntime(moejs.Options{})
		value, err := rt.RunScript(script)
		if err != nil {
			t.Fatalf("第 %d 个 Runtime 执行失败：%v", round+1, err)
		}
		number, _ := rt.Realm().ToNumber(value)
		if number != 42 {
			t.Fatalf("结果 %v，期望 42", number)
		}
	}
	t.Log("CompileScript 产物可跨 Runtime 复用")
}

// CallFunction 调用 JS 函数、以及把 Go 回调函数传进 JS。
func TestMoejsProbeCallback(t *testing.T) {
	rt := moejs.NewRuntime(moejs.Options{})
	r := rt.Realm()
	script, err := moejs.CompileScript("p2-cb", `(function(cb) { cb("ok", null); return 7; })`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	fn, err := rt.RunScript(script)
	if err != nil {
		t.Fatalf("执行失败：%v", err)
	}
	seen := ""
	callback := moejs.NativeFunc(func(_ *engine.Realm, _ engine.Value, args []engine.Value) (engine.Value, error) {
		if len(args) > 0 {
			seen = args[0].String()
		}
		return engine.Undefined(), nil
	})
	callbackValue, err := rt.FromGo(callback)
	if err != nil {
		t.Fatalf("FromGo(NativeFunc) 失败：%v", err)
	}
	result, err := rt.CallFunction(fn, engine.Undefined(), callbackValue)
	if err != nil {
		t.Fatalf("CallFunction 失败：%v", err)
	}
	if seen != "ok" {
		t.Fatalf("回调没收到参数：%q", seen)
	}
	if number, _ := r.ToNumber(result); number != 7 {
		t.Fatalf("返回值 %v，期望 7", number)
	}
	t.Log("CallFunction 与 Go 回调可用")
}
