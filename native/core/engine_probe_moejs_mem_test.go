//go:build moejs

package core

import (
	"errors"
	"os"
	"testing"

	"github.com/MoeForge/moejs"
	"github.com/MoeForge/moejs/engine"
	"github.com/dop251/goja"
)

// allocSource 造约 20 万个短字符串 + 对象，量级在 10MB 上下。
// 用来对比"有内存上限"与"无内存上限"的两种引擎行为。
const allocSource = `var sink = []; for (var i = 0; i < 200000; i++) { sink.push({x: i, s: "abcdefgh"}); } sink.length;`

// S9a：moejs 的内存上限能拦住模块自己疯狂分配。
//
// 这是 D1 唯一的硬收益（方案 §2 H3）：goja 没有任何内存上限，
// 一个第三方模块写 `new Array(1e9)` 就能把应用拖垮，静态扫描拦不住。
func TestMoejsProbeS9MemoryLimit(t *testing.T) {
	rt := moejs.NewRuntime(moejs.Options{MemoryLimit: 2 << 20})
	script, err := moejs.CompileScript("s9-alloc", allocSource)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	_, err = rt.RunScript(script)
	if !errors.Is(err, moejs.ErrMemoryLimit) {
		t.Fatalf("期望 ErrMemoryLimit，实际 %v", err)
	}
	stats := rt.Stats()
	t.Logf("S9a 通过：2MB 上限拦住分配，MemoryLimitHits=%d", stats.MemoryLimitHits)
}

// S9b：同一段脚本在 goja 下跑完且不报错。
//
// 这是对照组：不是"goja 有 bug"，而是它根本没有这个闸门。
func TestMoejsProbeS9GojaNoLimit(t *testing.T) {
	vm := goja.New()
	if _, err := vm.RunString(allocSource); err != nil {
		t.Fatalf("goja 执行失败（说明对照前提不成立）：%v", err)
	}
	t.Log("S9b 对照成立：goja 无内存上限，同脚本跑完")
}

// S9c：加载一份真实模块后，内存计量器能读到什么。
//
// 注意：AllocatedBytes 是"自上次 Load/SetGlobal 成功以来的分配量"，
// 不是稳态存活字节。H2（内存更低）无法用 Stats() 证明，必须到 P3
// 用进程 RSS 在 64 实例稳态下对比——本用例只确认计量口存在。
func TestMoejsProbeS9LiveBytes(t *testing.T) {
	code, err := os.ReadFile("../../modules/hongguo/main.js")
	if err != nil {
		t.Fatalf("读取模块失败：%v", err)
	}
	rt := moejs.NewRuntime(moejs.Options{MemoryLimit: 64 << 20})
	r := rt.Realm()
	module, exports, host := r.NewObject(), r.NewObject(), r.NewObject()
	if err := module.SetProp(r, r.KeyFromGoString("exports"), engine.ObjectValue(exports)); err != nil {
		t.Fatalf("设置 exports 失败：%v", err)
	}
	script, err := moejs.CompileFunction("hongguo-live", "module, exports, host", string(code), moejs.FunctionOptions{})
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	load, err := rt.RunScript(script)
	if err != nil {
		t.Fatalf("RunScript 失败：%v", err)
	}
	if _, err := rt.CallFunction(load, moejs.Undefined(), engine.ObjectValue(module), engine.ObjectValue(exports), engine.ObjectValue(host)); err != nil {
		t.Fatalf("执行失败：%v", err)
	}
	stats := rt.Stats()
	t.Logf("S9c 数据：加载 hongguo 的分配计量 AllocatedBytes=%d（%.1f KiB），Objects=%d（非稳态内存）",
		stats.AllocatedBytes, float64(stats.AllocatedBytes)/1024, stats.Objects)
}
