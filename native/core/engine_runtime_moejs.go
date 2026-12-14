//go:build moejs

package core

import (
	"context"
	"errors"
	"fmt"

	"github.com/MoeForge/moejs"
	"github.com/MoeForge/moejs/engine"
	"github.com/MoeForge/moejs/eventloop"
)

type jsProgram = moejs.Script

func jsCompile(name, source string) (*jsProgram, error) {
	return moejs.CompileScript(name, source)
}

// jsCompileLoose 与 jsCompile 等价：moejs 没有单独的严格模式开关。
func jsCompileLoose(name, source string) (*jsProgram, error) {
	return moejs.CompileScript(name, source)
}

func jsMustCompile(name, source string) *jsProgram {
	program, err := moejs.CompileScript(name, source)
	if err != nil {
		panic(err)
	}
	return program
}

// jsEngine 是一个 moejs 实例：eventloop、运行时与已绑定的模块调用入口。
//
// 与 goja 版同形：实例池只管生命周期与预算，引擎相关的一切在这里。
// 唯一刻意的差异是超时仍走 Terminate（实例销毁），与 goja 语义一致；
// Interrupt + ClearInterrupt 的可复用路径留到超时语义单独立项时再开。
type jsEngine struct {
	rt     *moejs.Runtime
	vm     *jsRuntime
	loop   *eventloop.Loop
	invoke engine.Value
}

func newJSEngine(p *jsProvider, instance *jsInstance) (*jsEngine, error) {
	// MemoryLimit 先不设：goja 侧无上限，一上来就设 32MB 会让解析 4MB 页面的
	// 模块直接失败，这是行为变化而不是收益。等 P4 拿到稳态内存数据再开。
	rt := moejs.NewRuntime(moejs.Options{})
	loop, err := eventloop.New(rt, eventloop.Options{})
	if err != nil {
		return nil, err
	}
	handle := &jsEngine{rt: rt, vm: newJSRuntime(rt), loop: loop}
	instance.engine = handle
	ready := make(chan error, 1)
	if queued := loop.RunOnLoop(func(*moejs.Runtime) {
		ready <- guardPanic(func() error { return handle.loadModule(p, instance) })
	}); !queued {
		loop.StopNoWait()
		return nil, errModuleLoopDead
	}
	// Start 起后台 goroutine 驱动 loop 并在绑定完成后立刻返回，再把初始化
	// 任务排进去；两者顺序无所谓——post 只入队，Start 后由 loop 消费。
	if err := loop.Start(); err != nil {
		loop.StopNoWait()
		return nil, err
	}
	if err := <-ready; err != nil {
		loop.StopNoWait()
		return nil, err
	}
	return handle, nil
}

// guardPanic 把宿主路径上的 panic 转成 error。
//
// moejs 对 loop 任务里的 panic 不做恢复，直接 unwind 会带崩进程；宿主函数
// 内部已经各自 recover，这一层兜住初始化与调用路径上的意外。
func guardPanic(run func() error) (err error) {
	defer func() {
		if recovered := recover(); recovered != nil {
			switch thrown := recovered.(type) {
			case jsThrow:
				err = errors.New(thrown.value.String())
			case jsValue:
				err = errors.New(thrown.value.String())
			case error:
				err = thrown
			default:
				err = fmt.Errorf("%v", thrown)
			}
		}
	}()
	return run()
}

func (handle *jsEngine) loadModule(p *jsProvider, instance *jsInstance) error {
	vm := handle.vm
	realm := vm.realm
	wrapper, err := handle.rt.RunScript(p.module.program)
	if err != nil {
		return moduleError(vm, instance.ctx, err)
	}
	if !engine.IsCallable(wrapper) {
		return errors.New("模块入口不是函数")
	}
	module := realm.NewObject()
	exports := realm.NewObject()
	if err := module.SetProp(realm, realm.KeyFromGoString("exports"), engine.ObjectValue(exports)); err != nil {
		return err
	}
	host := p.hostObject(instance)
	if _, err := handle.rt.CallFunction(wrapper, engine.Undefined(),
		engine.ObjectValue(module), engine.ObjectValue(exports), host.value); err != nil {
		return moduleError(vm, instance.ctx, err)
	}
	invoker, err := handle.rt.RunScript(moduleInvoker)
	if err != nil {
		return err
	}
	exported, err := module.GetProp(realm, realm.KeyFromGoString("exports"))
	if err != nil {
		return err
	}
	bound, err := handle.rt.CallFunction(invoker, engine.Undefined(), exported)
	if err != nil {
		return moduleError(vm, instance.ctx, err)
	}
	handle.invoke = bound
	return nil
}

// runtime 返回该实例所属的运行时。
func (instance *jsInstance) runtime() *jsRuntime {
	return instance.engine.vm
}

func (handle *jsEngine) stop() {
	if handle.loop != nil {
		handle.loop.StopNoWait()
	}
}

func (handle *jsEngine) call(callCtx context.Context, instance *jsInstance, function string, encoded []byte, invocation moduleInvocation) (string, bool, error) {
	type callbackResult struct {
		jsonText string
		errText  string
	}
	done := make(chan callbackResult, 1)
	started := make(chan struct{})
	queued := handle.loop.RunOnLoop(func(rt *moejs.Runtime) {
		defer close(started)
		_ = guardPanic(func() error {
			callback := engine.NativeFunc(func(_ *engine.Realm, _ engine.Value, args []engine.Value) (engine.Value, error) {
				text := ""
				if len(args) > 0 && !args[0].IsUndefined() && !args[0].IsNull() {
					text = args[0].String()
				}
				message := ""
				if len(args) > 1 && !args[1].IsUndefined() && !args[1].IsNull() {
					message = args[1].String()
				}
				select {
				case done <- callbackResult{jsonText: text, errText: message}:
				default:
				}
				return engine.Undefined(), nil
			})
			callbackValue, err := rt.FromGo(callback)
			if err != nil {
				select {
				case done <- callbackResult{errText: err.Error()}:
				default:
				}
				return nil
			}
			_, callErr := rt.CallFunction(handle.invoke, engine.Undefined(),
				moejs.String(function), moejs.String(string(encoded)), callbackValue)
			if callErr != nil {
				select {
				case done <- callbackResult{errText: callErr.Error()}:
				default:
				}
			}
			return nil
		})
	})
	if !queued {
		return "", false, errModuleLoopDead
	}
	select {
	case <-callCtx.Done():
		instance.retire()
		handle.loop.Terminate()
		return "", false, callCtx.Err()
	case <-started:
	}
	select {
	case <-callCtx.Done():
		instance.retire()
		handle.loop.Terminate()
		return "", false, callCtx.Err()
	case got := <-done:
		if got.errText != "" {
			return "", true, errors.New(got.errText)
		}
		return got.jsonText, true, nil
	}
}

func moduleError(vm *jsRuntime, ctx context.Context, err error) error {
	var interrupted *moejs.InterruptedError
	if errors.As(err, &interrupted) && ctx.Err() != nil {
		return ctx.Err()
	}
	var exception *moejs.Exception
	if !errors.As(err, &exception) {
		return err
	}
	if vm != nil && exception.Value.IsObject() {
		if message, getErr := vm.rt.Get(exception.Value, "message"); getErr == nil && !message.IsUndefined() {
			return errors.New(message.String())
		}
	}
	return errors.New(exception.Value.String())
}
