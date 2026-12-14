//go:build !moejs

package core

import (
	"context"
	"errors"

	"github.com/dop251/goja"
	"github.com/dop251/goja_nodejs/eventloop"
)

// jsProgram 是编译后的模块脚本，可在多个实例上重复执行。
type jsProgram = goja.Program

func jsCompile(name, source string) (*jsProgram, error) {
	return goja.Compile(name, source, true)
}

// jsCompileLoose 是测试用的非严格编译入口（与线上严格模式只差 strict）。
func jsCompileLoose(name, source string) (*jsProgram, error) {
	return goja.Compile(name, source, false)
}

func jsMustCompile(name, source string) *jsProgram {
	return goja.MustCompile(name, source, true)
}

// jsEngine 是一个 goja 实例：eventloop、运行时与已绑定的模块调用入口。
//
// 模块实例池只管生命周期与预算；引擎相关的一切（编译产物执行、调用协议、
// 超时打断、错误归因）都收在这里，换引擎时这一份整体替换。
type jsEngine struct {
	vm     *goja.Runtime
	loop   *eventloop.EventLoop
	invoke goja.Callable
}

func newJSEngine(p *jsProvider, instance *jsInstance) (*jsEngine, error) {
	loop := eventloop.NewEventLoop()
	engine := &jsEngine{loop: loop}
	// 先挂到实例上：模块加载期间 host 成员会通过 instance.runtime() 取运行时。
	instance.engine = engine
	ready := make(chan error, 1)
	go func() {
		loop.Run(func(vm *goja.Runtime) {
			engine.vm = vm
			vm.SetFieldNameMapper(goja.TagFieldNameMapper("json", true))
			installModuleGlobals(vm, p, instance)
			if err := engine.loadModule(p, instance, vm); err != nil {
				ready <- err
				return
			}
			ready <- nil
		})
		loop.Start()
	}()
	if err := <-ready; err != nil {
		loop.StopNoWait()
		return nil, err
	}
	return engine, nil
}

func (engine *jsEngine) loadModule(p *jsProvider, instance *jsInstance, vm *goja.Runtime) error {
	module, exports := vm.NewObject(), vm.NewObject()
	if err := module.Set("exports", exports); err != nil {
		return err
	}
	wrapper, err := vm.RunProgram(p.module.program)
	if err != nil {
		return moduleError(instance.ctx, err)
	}
	load, _ := goja.AssertFunction(wrapper)
	if _, err := load(goja.Undefined(), module, exports, p.hostObject(instance)); err != nil {
		return moduleError(instance.ctx, err)
	}
	invoker, err := vm.RunProgram(moduleInvoker)
	if err != nil {
		return err
	}
	bind, _ := goja.AssertFunction(invoker)
	bound, err := bind(goja.Undefined(), module.Get("exports"))
	if err != nil {
		return moduleError(instance.ctx, err)
	}
	engine.invoke, _ = goja.AssertFunction(bound)
	return nil
}

// runtime 返回该实例所属的运行时。
func (instance *jsInstance) runtime() *jsRuntime {
	return instance.engine.vm
}

func (engine *jsEngine) stop() {
	if engine.loop != nil {
		engine.loop.StopNoWait()
	}
}

// call 在 eventloop 上执行一次模块导出调用，返回原始 JSON 文本。
//
// 第二个返回值表示实例是否还能回池：goja 超时后会 Terminate，实例必死，
// 只有正常收到回调时才是 true。
func (engine *jsEngine) call(callCtx context.Context, instance *jsInstance, function string, encoded []byte, invocation moduleInvocation) (string, bool, error) {
	type callbackResult struct {
		jsonText string
		errText  string
	}
	done := make(chan callbackResult, 1)
	started := make(chan struct{})
	queued := engine.loop.RunOnLoop(func(vm *goja.Runtime) {
		close(started)
		_, invokeErr := engine.invoke(goja.Undefined(),
			vm.ToValue(function), vm.ToValue(string(encoded)),
			vm.ToValue(func(jsonValue, errorValue goja.Value) {
				text := ""
				if jsonValue != nil && !goja.IsUndefined(jsonValue) && !goja.IsNull(jsonValue) {
					text = jsonValue.String()
				}
				message := ""
				if errorValue != nil && !goja.IsUndefined(errorValue) && !goja.IsNull(errorValue) {
					message = errorValue.String()
				}
				select {
				case done <- callbackResult{jsonText: text, errText: message}:
				default:
				}
			}))
		if invokeErr != nil {
			select {
			case done <- callbackResult{errText: invokeErr.Error()}:
			default:
			}
		}
	})
	if !queued {
		return "", false, errModuleLoopDead
	}
	select {
	case <-callCtx.Done():
		instance.retire()
		engine.loop.Terminate()
		return "", false, callCtx.Err()
	case <-started:
	}
	select {
	case <-callCtx.Done():
		instance.retire()
		engine.loop.Terminate()
		return "", false, callCtx.Err()
	case got := <-done:
		if got.errText != "" {
			return "", true, errors.New(got.errText)
		}
		return got.jsonText, true, nil
	}
}

func moduleError(ctx context.Context, err error) error {
	var interrupted *goja.InterruptedError
	if errors.As(err, &interrupted) && ctx.Err() != nil {
		return ctx.Err()
	}
	var exception *goja.Exception
	if !errors.As(err, &exception) {
		return err
	}
	if cause := exception.Unwrap(); cause != nil {
		return cause
	}
	if thrown, ok := exception.Value().(*goja.Object); ok {
		if message := thrown.Get("message"); message != nil && !goja.IsUndefined(message) {
			return errors.New(message.String())
		}
	}
	return errors.New(exception.Value().String())
}
