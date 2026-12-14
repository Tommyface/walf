//go:build !moejs

package core

import (
	"reflect"
	"strconv"

	"github.com/dop251/goja"
)

// 引擎耦合的唯一生产落点。
//
// 本文件的类型别名与构造函数，是全仓库仅有的"直接写出具体引擎类型"的地方。
// host 成员表、兼容层、字节与对象构造只认这里的 js* 名字；换引擎时改本文件，
// 再补一份带 build tag 的适配文件即可。
//
// 这里不用接口抽象：goja.Value 的方法集（String/Export/ToObject/ToInteger…）
// 在另一引擎上签名不同，包一层接口反而要写两百行转发且每处调用都可能踩空。
// 用类型别名 + 少量构造/转换函数，把"类型从哪来"集中成一句话，改的时候一处换。

type jsRuntime = goja.Runtime
type jsValue = goja.Value
type jsCall = goja.FunctionCall

// jsEngineName 是当前构建使用的 JS 引擎，写进诊断快照用于灰度归因。
const jsEngineName = "goja"

// jsFlagTrue 是对象属性描述符里的"可写/可枚举/可配置"。
const jsFlagTrue = goja.FLAG_TRUE

// jsBytes 标记"字节入参/出参"。
//
// JS 侧两种形态都接受：字符串按 UTF-8 取字节，Uint8Array / ArrayBuffer 按原始
// 字节。返回值一律给 Uint8Array——与 host 既有行为一致，模块可直接读 length。
type jsBytes []byte

// jsObject 是"边写边挂"的对象句柄，用于树形构造（parseHtml）与需要保持键顺序
// 的返回值（parseUrl）。map 会丢顺序，模块若用 Object.keys 逐个取字段，
// 顺序变化就是行为变化，所以不用 map。
type jsObject struct {
	vm     *jsRuntime
	obj    *goja.Object
	length int
}

func jsNewObject(vm *jsRuntime) *jsObject {
	return &jsObject{vm: vm, obj: vm.NewObject()}
}

// jsNewArray 造一个 JS 数组句柄；Push 按追加顺序写入，避免每次读 length。
func jsNewArray(vm *jsRuntime) *jsObject {
	return &jsObject{vm: vm, obj: vm.NewArray()}
}

func (object *jsObject) Push(value any) {
	_ = object.obj.Set(strconv.Itoa(object.length), jsToValue(object.vm, value))
	object.length++
}

func (object *jsObject) Set(key string, value any) {
	_ = object.obj.Set(key, jsToValue(object.vm, value))
}

func (object *jsObject) Get(key string) jsValue {
	return object.obj.Get(key)
}

func (object *jsObject) Value() jsValue {
	return object.obj
}

func jsNull() jsValue {
	return goja.Null()
}

func jsUndefined() jsValue {
	return goja.Undefined()
}

func jsIsNull(value jsValue) bool {
	return value == nil || goja.IsNull(value)
}

func jsIsUndefined(value jsValue) bool {
	return value == nil || goja.IsUndefined(value)
}

// jsBytesValue 把字节包成 Uint8Array。
//
// 不复制底层数组：与原实现一致，调用方拿到的视图与入参共享内存。
func jsBytesValue(vm *jsRuntime, data []byte) jsValue {
	if data == nil {
		data = []byte{}
	}
	array, err := vm.New(vm.Get("Uint8Array"), vm.ToValue(vm.NewArrayBuffer(data)))
	if err != nil {
		panic(err)
	}
	return array
}

// jsValueBytes 从 JS 值取字节：字符串按 UTF-8，其余按 Uint8Array/ArrayBuffer。
func jsValueBytes(vm *jsRuntime, value jsValue) ([]byte, error) {
	if text, ok := value.Export().(string); ok {
		return []byte(text), nil
	}
	var data []byte
	if err := vm.ExportTo(value, &data); err != nil {
		return nil, err
	}
	return append([]byte(nil), data...), nil
}

// jsToValue 把桥接层的返回值转成 JS 值。
//
// 已经是 JS 值的原样返回；jsBytes 转 Uint8Array；其余交给引擎的通用转换。
func jsToValue(vm *jsRuntime, value any) jsValue {
	switch typed := value.(type) {
	case nil:
		return jsNull()
	case jsValue:
		return typed
	case *jsObject:
		return typed.obj
	case jsBytes:
		return jsBytesValue(vm, typed)
	default:
		return vm.ToValue(value)
	}
}

// jsInvoke 以可变参数调用一个 JS 函数，this 为 undefined。
//
// exclusive 需要把参数原样转发；这个动作在 goja 与 moejs 上都是"取 callable
// 再调用"，但取 callable 的断言 API 不同，所以收在这里。
func jsInvoke(vm *jsRuntime, function jsValue, args []jsValue) jsValue {
	callable, ok := goja.AssertFunction(function)
	if !ok {
		panic(vm.NewTypeError("需要一个函数"))
	}
	result, err := callable(jsUndefined(), args...)
	if err != nil {
		panic(err)
	}
	return result
}

// jsGoError 把 Go error 包成 JS 异常值。
func jsGoError(vm *jsRuntime, err error) jsValue {
	return vm.NewGoError(err)
}

// jsTypeError 构造一个可 panic 的 TypeError 值。
//
// 返回值刻意是 any：goja 下是 *goja.Object（panic 后由引擎转成 TypeError），
// moejs 下是适配层自己的抛出值，由 NativeFunc 包装里的 recover 转成异常。
func jsTypeError(vm *jsRuntime, message string) any {
	return vm.NewTypeError(message)
}

// jsToObject 把 JS 值取成对象句柄；调用方保证该值是对象。
func jsToObject(vm *jsRuntime, value jsValue) *jsObject {
	return &jsObject{vm: vm, obj: value.ToObject(vm)}
}

// jsGet 读对象属性；属性不存在时 goja 返回 nil，与 jsIsUndefined 一起判空。
func jsGet(object *jsObject, key string) jsValue {
	return object.obj.Get(key)
}

// jsKeys 列出对象自身的可枚举键。
func jsKeys(object *jsObject) []string {
	return object.obj.Keys()
}

// jsGlobalHas 判断全局是否已有该属性。
func jsGlobalHas(vm *jsRuntime, name string) bool {
	value := vm.GlobalObject().Get(name)
	return value != nil && !jsIsUndefined(value)
}

// jsDefineGlobalAlias 把 name 定义成指向全局对象自身的不可删属性。
func jsDefineGlobalAlias(vm *jsRuntime, name string) {
	global := vm.GlobalObject()
	_ = global.DefineDataProperty(name, global, jsFlagTrue, jsFlagTrue, jsFlagTrue)
}

// jsSetGlobal 设置全局属性。
func jsSetGlobal(vm *jsRuntime, name string, value any) {
	_ = vm.GlobalObject().Set(name, jsToValue(vm, value))
}

// 以下三个是反射桥的引擎侧钩子，与 engine_bind.go 配套。

// engineNeedsBridge：goja 自己的反射能处理普通 Go 函数签名，只有已标注
// jsBytes / jsValue 的才需要桥（needsBridge 里已单独判断）。
func engineNeedsBridge(typ reflect.Type) bool {
	return false
}

func engineExportInto(vm *jsRuntime, value jsValue, target any) error {
	return vm.ExportTo(value, target)
}

func engineWrapCall(vm *jsRuntime, function func(jsCall) jsValue) any {
	return function
}
