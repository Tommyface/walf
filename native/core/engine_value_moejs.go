//go:build moejs

package core

import (
	"errors"
	"fmt"
	"math"
	"reflect"
	"strconv"

	"github.com/MoeForge/moejs"
	"github.com/MoeForge/moejs/engine"
)

// moejs 下的值层。与 engine_value.go 一一对应，函数签名相同；差异集中在
// 两点：moejs 的 Value 是值类型（零值有语义，所以用 valid 标记"没有值"），
// 且对象操作要带 Realm，所以 jsValue 自带 runtime 指针。
//
// 公共代码只对 jsValue 调 String() / ToInteger() / ToBoolean()，这三个方法
// 在下面都实现了，语义对齐 goja（空值转 0、JS truthiness）。

// jsEngineName 是当前构建使用的 JS 引擎，写进诊断快照用于灰度归因。
const jsEngineName = "moejs"

type jsRuntime struct {
	rt    *moejs.Runtime
	realm *engine.Realm
}

func newJSRuntime(rt *moejs.Runtime) *jsRuntime {
	return &jsRuntime{rt: rt, realm: rt.Realm()}
}

type jsValue struct {
	runtime *jsRuntime
	value   engine.Value
	valid   bool
}

func wrapJSValue(vm *jsRuntime, value engine.Value) jsValue {
	return jsValue{runtime: vm, value: value, valid: true}
}

func (value jsValue) String() string {
	if !value.valid {
		return ""
	}
	return value.value.String()
}

func (value jsValue) ToInteger() int64 {
	if !value.valid || value.runtime == nil {
		return 0
	}
	number, err := value.runtime.realm.ToNumber(value.value)
	if err != nil || math.IsNaN(number) || math.IsInf(number, 0) {
		return 0
	}
	return int64(number)
}

func (value jsValue) ToBoolean() bool {
	if !value.valid {
		return false
	}
	switch {
	case value.value.IsUndefined(), value.value.IsNull():
		return false
	case value.value.IsBool():
		return value.value.IsTrue()
	case value.value.IsNumber():
		number := value.value.AsNumber()
		return number != 0 && !math.IsNaN(number)
	case value.value.IsString():
		return value.value.String() != ""
	default:
		return true
	}
}

func (value jsValue) Export() any {
	if !value.valid || value.runtime == nil {
		return nil
	}
	converted, err := value.runtime.rt.ToGo(value.value)
	if err != nil {
		return nil
	}
	return converted
}

// jsBytes 标记"字节入参/出参"，与 goja 版同义。
type jsBytes []byte

// jsCall 是可变实参列表；Argument 越界返回 undefined，与 goja 的 FunctionCall 一致。
type jsCall struct {
	Arguments []jsValue
}

func (call jsCall) Argument(index int) jsValue {
	if index < 0 || index >= len(call.Arguments) {
		return jsUndefined()
	}
	return call.Arguments[index]
}

type jsObject struct {
	vm     *jsRuntime
	obj    *engine.Object
	length int
}

func jsNewObject(vm *jsRuntime) *jsObject {
	return &jsObject{vm: vm, obj: vm.realm.NewObject()}
}

func jsNewArray(vm *jsRuntime) *jsObject {
	return &jsObject{vm: vm, obj: vm.realm.NewArray()}
}

func (object *jsObject) setKey(key string, value any) {
	converted := jsToValue(object.vm, value)
	_ = object.obj.SetProp(object.vm.realm, object.vm.realm.KeyFromGoString(key), converted.value)
}

func (object *jsObject) Push(value any) {
	object.setKey(strconv.Itoa(object.length), value)
	object.length++
}

func (object *jsObject) Set(key string, value any) {
	object.setKey(key, value)
}

func (object *jsObject) Get(key string) jsValue {
	value, err := object.obj.GetProp(object.vm.realm, object.vm.realm.KeyFromGoString(key))
	if err != nil {
		return jsUndefined()
	}
	return wrapJSValue(object.vm, value)
}

func (object *jsObject) Value() jsValue {
	return wrapJSValue(object.vm, engine.ObjectValue(object.obj))
}

func jsNull() jsValue {
	return jsValue{value: engine.Null(), valid: true}
}

func jsUndefined() jsValue {
	return jsValue{value: engine.Undefined(), valid: true}
}

func jsIsNull(value jsValue) bool {
	return !value.valid || value.value.IsNull()
}

func jsIsUndefined(value jsValue) bool {
	return !value.valid || value.value.IsUndefined()
}

func jsBytesValue(vm *jsRuntime, data []byte) jsValue {
	if data == nil {
		data = []byte{}
	}
	array, err := vm.realm.NewUint8Array(data, nil)
	if err != nil {
		panic(err)
	}
	return wrapJSValue(vm, engine.ObjectValue(array))
}

// jsValueBytes 取字节：字符串按 UTF-8，Uint8Array/ArrayBuffer 走元素解码。
//
// 不直接用 ToGoInto(&[]byte)：moejs 的通用转换对 typed array 给的是元素数组，
// 是否落到 []byte 取决于版本；先试 ToGoInto，失败再按元素逐个转。
func jsValueBytes(vm *jsRuntime, value jsValue) ([]byte, error) {
	if !value.valid {
		return nil, errors.New("空值")
	}
	if value.value.IsString() {
		return []byte(value.value.String()), nil
	}
	var data []byte
	if err := vm.rt.ToGoInto(value.value, &data); err == nil {
		return append([]byte(nil), data...), nil
	}
	converted, err := vm.rt.ToGo(value.value)
	if err != nil {
		return nil, err
	}
	list, ok := converted.([]any)
	if !ok {
		return nil, errors.New("需要字符串或字节数组")
	}
	data = make([]byte, 0, len(list))
	for _, item := range list {
		number, ok := item.(float64)
		if !ok || number < 0 || number > 255 {
			return nil, errors.New("需要字符串或字节数组")
		}
		data = append(data, byte(number))
	}
	return data, nil
}

func jsToValue(vm *jsRuntime, value any) jsValue {
	switch typed := value.(type) {
	case nil:
		return jsNull()
	case jsValue:
		return typed
	case *jsObject:
		if typed == nil {
			return jsNull()
		}
		return typed.Value()
	case jsBytes:
		return jsBytesValue(vm, typed)
	case func(jsCall) jsValue:
		return jsToValue(vm, engineWrapCall(vm, typed))
	case map[string]any:
		// 成员的命名空间（crypto / parse / console）值是宿主函数，不能直接
		// 交给 FromGo（它不认识 func(jsCall) jsValue），逐键递归转换。
		object := jsNewObject(vm)
		for key, item := range typed {
			object.Set(key, item)
		}
		return object.Value()
	default:
		converted, err := vm.rt.FromGo(value)
		if err != nil {
			panic(err)
		}
		return wrapJSValue(vm, converted)
	}
}

func jsInvoke(vm *jsRuntime, function jsValue, args []jsValue) jsValue {
	if !function.valid || !engine.IsCallable(function.value) {
		panic(jsTypeError(vm, "需要一个函数"))
	}
	converted := make([]engine.Value, len(args))
	for index, arg := range args {
		converted[index] = arg.value
	}
	result, err := vm.rt.CallFunction(function.value, engine.Undefined(), converted...)
	if err != nil {
		panic(err)
	}
	return wrapJSValue(vm, result)
}

func jsGoError(vm *jsRuntime, err error) jsValue {
	object := vm.realm.NewError(engine.KindError, "%s", err.Error())
	return wrapJSValue(vm, engine.ObjectValue(object))
}

// jsThrow 是在宿主函数里抛出 JS 值的载体：由 NativeFunc 包装里的 recover
// 转成 engine 异常。moejs 对宿主函数里的 panic 不做恢复，不转就会崩进程。
type jsThrow struct {
	value engine.Value
}

func (thrown jsThrow) Error() string { return thrown.value.String() }

func jsTypeError(vm *jsRuntime, message string) any {
	object := vm.realm.NewError(engine.KindTypeError, "%s", message)
	return jsThrow{value: engine.ObjectValue(object)}
}

func jsToObject(vm *jsRuntime, value jsValue) *jsObject {
	if !value.valid || !value.value.IsObject() {
		// goja 的 ToObject 会把原始值包成包装对象，属性读取得到 undefined；
		// 给空对象行为等价，且不必区分 String / Number 包装。
		return jsNewObject(vm)
	}
	return &jsObject{vm: vm, obj: value.value.AsObject()}
}

func jsGet(object *jsObject, key string) jsValue {
	return object.Get(key)
}

func jsKeys(object *jsObject) []string {
	keys, err := object.vm.realm.EnumerableOwnKeys(object.obj)
	if err != nil {
		return nil
	}
	names := make([]string, 0, len(keys))
	for _, key := range keys {
		switch {
		case key.IsString():
			names = append(names, key.ToJSString(object.vm.realm).GoString())
		case key.IsIndex():
			names = append(names, strconv.FormatUint(uint64(key.Index()), 10))
		}
	}
	return names
}

func jsGlobalHas(vm *jsRuntime, name string) bool {
	value, err := vm.rt.Get(engine.ObjectValue(vm.realm.Global), name)
	if err != nil {
		return false
	}
	return !value.IsUndefined()
}

func jsDefineGlobalAlias(vm *jsRuntime, name string) {
	_ = vm.rt.SetGlobal(name, engine.ObjectValue(vm.realm.Global))
}

func jsSetGlobal(vm *jsRuntime, name string, value any) {
	_ = vm.rt.SetGlobal(name, jsToValue(vm, value))
}

// 以下三个是反射桥的引擎侧钩子，与 engine_bind.go 配套。

// engineNeedsBridge：moejs 不认识任意 Go 函数签名，所有函数都必须经桥包装。
func engineNeedsBridge(typ reflect.Type) bool {
	return typ.Kind() == reflect.Func
}

func engineExportInto(vm *jsRuntime, value jsValue, target any) error {
	if !value.valid {
		return errors.New("空值")
	}
	return vm.rt.ToGoInto(value.value, target)
}

// engineWrapCall 把宿主函数包成 moejs 的 NativeFunc，并兜住 panic。
func engineWrapCall(vm *jsRuntime, function func(jsCall) jsValue) any {
	return moejs.NativeFunc(func(realm *engine.Realm, this engine.Value, args []engine.Value) (result engine.Value, err error) {
		defer func() {
			if recovered := recover(); recovered != nil {
				result = engine.Undefined()
				switch thrown := recovered.(type) {
				case jsThrow:
					err = realm.Throw(thrown.value)
				case jsValue:
					err = realm.Throw(thrown.value)
				case error:
					err = thrown
				default:
					err = fmt.Errorf("%v", thrown)
				}
			}
		}()
		call := jsCall{Arguments: make([]jsValue, len(args))}
		for index, arg := range args {
			call.Arguments[index] = wrapJSValue(vm, arg)
		}
		output := function(call)
		if !output.valid {
			return engine.Undefined(), nil
		}
		return output.value, nil
	})
}
