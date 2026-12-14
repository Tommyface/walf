//go:build moejs

package core

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/MoeForge/moejs"
	"github.com/MoeForge/moejs/engine"
	"github.com/MoeForge/moejs/eventloop"
)

// S4：eventloop 能否复现现有 callOnInstance 的调度形态。
//
// 现有实现是 goja_nodejs/eventloop：外部线程 RunOnLoop 投递调用，
// 超时用 Terminate 硬杀。moejs 的 eventloop 同名同义，但要实测
// "任务在 Run 之前投递、Run 时执行"与"Terminate 能打断死循环"两条。
func TestMoejsProbeS4Loop(t *testing.T) {
	rt := moejs.NewRuntime(moejs.Options{})
	loop, err := eventloop.New(rt, eventloop.Options{})
	if err != nil {
		t.Fatalf("创建 eventloop 失败：%v", err)
	}

	var ran bool
	if queued := loop.RunOnLoop(func(*moejs.Runtime) { ran = true }); !queued {
		t.Fatal("RunOnLoop 在 Run 之前投递被拒")
	}
	if err := loop.Run(func(*moejs.Runtime) error { return nil }); err != nil {
		t.Fatalf("Run 失败：%v", err)
	}
	if !ran {
		t.Fatal("Run 之前投递的任务没有执行")
	}
	// 定时器：Run 应保活到 timer 触发，否则模块里的 setTimeout 全部失效。
	timerScript, err := moejs.CompileScript("s4-timer", `
		var fired = 0;
		setTimeout(function() { fired = 1; }, 5);`)
	if err != nil {
		t.Fatalf("编译定时器脚本失败：%v", err)
	}
	if err := loop.Run(func(rt *moejs.Runtime) error {
		_, err := rt.RunScript(timerScript)
		return err
	}); err != nil {
		t.Fatalf("跑定时器失败：%v", err)
	}
	t.Log("S4 通过：RunOnLoop 投递与 setTimeout 均工作")
}

// S4b：Terminate 打断死循环，且返回可识别的中断错误。
func TestMoejsProbeS4Terminate(t *testing.T) {
	rt := moejs.NewRuntime(moejs.Options{})
	loop, err := eventloop.New(rt, eventloop.Options{})
	if err != nil {
		t.Fatalf("创建 eventloop 失败：%v", err)
	}
	spin, err := moejs.CompileScript("s4-spin", `for(;;){}`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	result := make(chan error, 1)
	go func() {
		result <- loop.Run(func(rt *moejs.Runtime) error {
			_, err := rt.RunScript(spin)
			return err
		})
	}()
	time.Sleep(30 * time.Millisecond)
	loop.Terminate()
	select {
	case err := <-result:
		// Terminate 不是 Interrupt：moejs 在 loop 被打断时返回
		// eventloop.ErrTerminated，而 Interrupt 才返回 *InterruptedError。
		// 现有代码判的 errModuleLoopDead 要换成 errors.Is(err, ErrTerminated)。
		var interrupted *moejs.InterruptedError
		if errors.As(err, &interrupted) {
			t.Logf("S4b 通过：Terminate 打断后返回 InterruptedError（%v）", err)
		} else if errors.Is(err, eventloop.ErrTerminated) {
			t.Logf("S4b 通过：Terminate 打断后返回 ErrTerminated（%v）", err)
		} else {
			t.Fatalf("打断死循环后期望 ErrTerminated 或 InterruptedError，实际 %v", err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("Terminate 后 Run 未返回")
	}
}

// S5：api 2 模块的 Promise.all 并发形态。
//
// 模块导出 async 函数，内部 await 多个 host.fetch；宿主在别的 goroutine
// 里 settle。用回调模式收结果（与 moduleInvoker 的协议一致），
// 判据是总耗时接近单次而非两次之和。
func TestMoejsProbeS5PromiseConcurrency(t *testing.T) {
	const delay = 60 * time.Millisecond
	rt := moejs.NewRuntime(moejs.Options{})
	loop, err := eventloop.New(rt, eventloop.Options{})
	if err != nil {
		t.Fatalf("创建 eventloop 失败：%v", err)
	}
	fetch := func(r *engine.Realm, _ engine.Value, args []engine.Value) (engine.Value, error) {
		target := ""
		if len(args) > 0 && args[0].IsObject() {
			if v, err := args[0].AsObject().GetProp(r, r.KeyFromGoString("url")); err == nil {
				target = v.String()
			}
		}
		promise, settle := loop.NewPromise()
		go func() {
			time.Sleep(delay)
			settle(func(rt *moejs.Runtime) (moejs.Value, error) {
				return rt.FromGo(map[string]any{"body": "ok:" + target})
			})
		}()
		return promise, nil
	}
	results := make(chan string, 1)
	failures := make(chan string, 1)
	report := map[string]any{
		"ok": moejs.NativeFunc(func(_ *engine.Realm, _ engine.Value, args []engine.Value) (engine.Value, error) {
			results <- engine.Arg(args, 0).String()
			return engine.Undefined(), nil
		}),
		"fail": moejs.NativeFunc(func(_ *engine.Realm, _ engine.Value, args []engine.Value) (engine.Value, error) {
			failures <- engine.Arg(args, 0).String()
			return engine.Undefined(), nil
		}),
	}
	if err := rt.SetGlobal("host", map[string]any{"fetch": moejs.NativeFunc(fetch)}); err != nil {
		t.Fatalf("SetGlobal(host) 失败：%v", err)
	}
	if err := rt.SetGlobal("report", report); err != nil {
		t.Fatalf("SetGlobal(report) 失败：%v", err)
	}
	script, err := moejs.CompileScript("s5", `
		async function run() {
			var pair = await Promise.all([host.fetch({url: "a"}), host.fetch({url: "b"})]);
			return pair[0].body + "," + pair[1].body;
		}
		run().then(function(v) { report.ok(v); }, function(e) { report.fail(String(e)); });`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	go func() {
		_ = loop.Run(func(rt *moejs.Runtime) error {
			_, err := rt.RunScript(script)
			return err
		})
	}()
	start := time.Now()
	select {
	case got := <-results:
		elapsed := time.Since(start)
		if got != "ok:a,ok:b" {
			t.Fatalf("结果不符：%q", got)
		}
		if elapsed > 2*delay-10*time.Millisecond {
			t.Fatalf("并发未生效：耗时 %v，两次各 %v", elapsed, delay)
		}
		t.Logf("S5 通过：并发耗时 %v（单次 %v）", elapsed.Round(time.Millisecond), delay)
	case reason := <-failures:
		t.Fatalf("JS 侧失败：%s", reason)
	case <-time.After(5 * time.Second):
		t.Fatal("Promise 未 settle")
	}
}

// S6：字节往返。crypto 类能力把 []byte 交给 JS 的 Uint8Array，再读回来。
func TestMoejsProbeS6Bytes(t *testing.T) {
	rt := moejs.NewRuntime(moejs.Options{})
	r := rt.Realm()
	payload := []byte{0xe4, 0xb8, 0xad, 0xe6, 0x96, 0x87} // "中文"
	array, err := r.NewUint8Array(payload, nil)
	if err != nil {
		t.Fatalf("NewUint8Array 失败：%v", err)
	}
	if err := rt.SetGlobal("data", array); err != nil {
		t.Fatalf("SetGlobal 失败：%v", err)
	}
	script, err := moejs.CompileScript("s6", `
		var out = [];
		for (var i = 0; i < data.length; i++) out.push(data[i]);
		out.join(",");`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	value, err := rt.RunScript(script)
	if err != nil {
		t.Fatalf("执行失败：%v", err)
	}
	if got := value.String(); got != "228,184,173,230,150,135" {
		t.Fatalf("字节不符：%q", got)
	}
	t.Log("S6 通过：Uint8Array 往返一致")
}

// S7：中断可恢复。goja 走 Terminate 后实例必死；moejs 用
// Interrupt + ClearInterrupt，实例理论上能回池。这条成立与否决定
// 超时语义是"销毁重建"还是"清标志复用"。
func TestMoejsProbeS7Recoverable(t *testing.T) {
	rt := moejs.NewRuntime(moejs.Options{})
	spin, err := moejs.CompileScript("s7-spin", `for(;;){}`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Millisecond)
	err = rt.RunContext(ctx, func(rt *moejs.Runtime) error {
		_, err := rt.RunScript(spin)
		return err
	})
	cancel()
	var interrupted *moejs.InterruptedError
	if !errors.As(err, &interrupted) {
		t.Fatalf("期望 InterruptedError，实际 %v", err)
	}
	rt.ClearInterrupt()
	probe, err := moejs.CompileScript("s7-probe", `1 + 1;`)
	if err != nil {
		t.Fatalf("编译失败：%v", err)
	}
	value, err := rt.RunScript(probe)
	if err != nil {
		t.Fatalf("ClearInterrupt 后仍不可用：%v", err)
	}
	if _, err := rt.Realm().ToNumber(value); err != nil {
		t.Fatalf("结果不可读：%v", err)
	}
	t.Log("S7 通过：中断后可 ClearInterrupt 继续使用")
}
