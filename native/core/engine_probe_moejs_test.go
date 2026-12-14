//go:build moejs

package core

import (
	"os"
	"testing"

	"github.com/MoeForge/moejs"
	"github.com/MoeForge/moejs/engine"
)

// S1：一份真实模块源码能否以 CJS IIFE 形态在 moejs 里加载并取出五导出。
//
// 对应方案 §6 P0/S1。判据不是"能跑出数据"（要网络），而是
// "包装形态成立、exports 里的五个函数都是可调用的 JS 函数"。
func TestMoejsProbeS1CJSIIFE(t *testing.T) {
	code, err := os.ReadFile("../../modules/hongguo/main.js")
	if err != nil {
		t.Fatalf("读取模块源码失败：%v", err)
	}

	rt := moejs.NewRuntime(moejs.Options{})
	r := rt.Realm()
	module := r.NewObject()
	exports := r.NewObject()
	if err := module.SetProp(r, r.KeyFromGoString("exports"), engine.ObjectValue(exports)); err != nil {
		t.Fatalf("设置 module.exports 失败：%v", err)
	}
	host := r.NewObject()

	script, err := moejs.CompileFunction("hongguo", "module, exports, host", string(code), moejs.FunctionOptions{})
	if err != nil {
		t.Fatalf("CompileFunction 失败：%v", err)
	}
	load, err := rt.RunScript(script)
	if err != nil {
		t.Fatalf("RunScript 失败：%v", err)
	}
	if !engine.IsCallable(load) {
		t.Fatal("RunScript 返回的不是函数")
	}
	if _, err := rt.CallFunction(load, engine.Undefined(), engine.ObjectValue(module), engine.ObjectValue(exports), engine.ObjectValue(host)); err != nil {
		t.Fatalf("执行模块 IIFE 失败：%v", err)
	}

	exported, err := module.GetProp(r, r.KeyFromGoString("exports"))
	if err != nil {
		t.Fatalf("读取 module.exports 失败：%v", err)
	}
	if !exported.IsObject() {
		t.Fatalf("module.exports 不是对象，实际类型 %v", exported.Type())
	}
	target := exported.AsObject()
	// 四个基础动作来自 source.RequiredActions，search 为 hongguo 声明的可选能力。
	for _, name := range []string{"categories", "catalogPage", "search", "detail", "resolveMedia"} {
		value, err := target.GetProp(r, r.KeyFromGoString(name))
		if err != nil {
			t.Fatalf("读取导出 %s 失败：%v", name, err)
		}
		if !engine.IsCallable(value) {
			t.Fatalf("导出 %s 不是函数", name)
		}
	}
	t.Log("S1 通过：5 个导出全部可调用")
}
