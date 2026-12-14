package core

import (
	"reflect"
)

// 宿主能力的反射桥。
//
// 为什么需要这一层：goja 把 JS 实参映射到 Go 形参时，对 []byte 只认
// Uint8Array / ArrayBuffer；字符串会直接抛 "could not convert ... to core.jsBytes"，
// 而本项目的加密、编码能力一直允许传字符串——不做桥，22 个模块里所有传
// 字符串的签名调用会当场失败（已用变异测试确认：去掉桥后
// TestHostBridgeBytesAndStringAgree 与 TestHostParseAndCryptoNamespaces 同时红）。
//
// 所以成员表写成"纯 Go 签名"（jsBytes / jsValue / 基础类型），由这里统一
// 包装成引擎可挂载的 callable：入参按 jsBytes 规则取字节，返回值按 jsBytes
// 规则给 Uint8Array，末尾 error 转异常。
//
// 现存能力里只有 4 个函数需要"引擎特例"（exclusive / reportProgress /
// requestText / 调用协议回调），它们直接用 jsCall，不走桥。

var (
	jsValueType = reflect.TypeOf((*jsValue)(nil)).Elem()
	jsBytesType = reflect.TypeOf(jsBytes(nil))
	errorType   = reflect.TypeOf((*error)(nil)).Elem()
	jsCallType  = reflect.TypeOf(jsCallSample)
)

// jsCallSample 只用来取 func(jsCall) jsValue 的反射类型；goja 与 moejs 下
// jsValue 的零值写法不同，用函数体统一。
func jsCallSample(jsCall) jsValue {
	var zero jsValue
	return zero
}

// bindMembers 就地生成绑定后的成员表：函数按需包装，嵌套命名空间递归处理，
// 非函数值原样保留。
func bindMembers(vm *jsRuntime, members map[string]any) map[string]any {
	for name, value := range members {
		members[name] = bindValue(vm, value)
	}
	return members
}

func bindValue(vm *jsRuntime, value any) any {
	switch typed := value.(type) {
	case map[string]any:
		return bindMembers(vm, typed)
	case func(jsCall) jsValue:
		// 引擎特例形态：goja 原样交给 vm.ToValue 包装，moejs 转 NativeFunc。
		return engineWrapCall(vm, typed)
	default:
		reflected := reflect.ValueOf(value)
		if reflected.IsValid() && reflected.Kind() == reflect.Func {
			return bindFunc(vm, reflected)
		}
		return value
	}
}

// bindFunc 把签名里含 jsBytes / jsValue 的函数包成 callable。
//
// 不含这两类类型的函数原样返回：goja 自己的反射已经能处理 struct 入参、
// 多返回值与末尾 error，没必要多绕一次反射。
func bindFunc(vm *jsRuntime, function reflect.Value) any {
	typ := function.Type()
	if !needsBridge(typ) {
		return function.Interface()
	}
	return func(call jsCall) jsValue {
		args := make([]reflect.Value, 0, typ.NumIn())
		fixed := typ.NumIn()
		if typ.IsVariadic() {
			fixed--
		}
		for index := 0; index < fixed; index++ {
			args = append(args, bridgeArg(vm, typ.In(index), call.Argument(index)))
		}
		if typ.IsVariadic() {
			element := typ.In(typ.NumIn() - 1).Elem()
			for index := fixed; index < len(call.Arguments); index++ {
				args = append(args, bridgeArg(vm, element, call.Arguments[index]))
			}
		}
		return bridgeResult(vm, function.Call(args))
	}
}

func needsBridge(typ reflect.Type) bool {
	if typ == jsCallType || typ.IsVariadic() || engineNeedsBridge(typ) {
		return true
	}
	for index := 0; index < typ.NumIn(); index++ {
		if bridgeType(typ.In(index)) {
			return true
		}
	}
	for index := 0; index < typ.NumOut(); index++ {
		if bridgeType(typ.Out(index)) {
			return true
		}
	}
	return false
}

func bridgeType(typ reflect.Type) bool {
	return typ == jsValueType || typ == jsBytesType
}

// bridgeArg 把一个 JS 实参转成形参类型的 Go 值。
func bridgeArg(vm *jsRuntime, typ reflect.Type, value jsValue) reflect.Value {
	if typ == jsValueType {
		return reflect.ValueOf(value)
	}
	out := reflect.New(typ).Elem()
	switch {
	case typ == jsBytesType:
		data, err := jsValueBytes(vm, value)
		if err != nil {
			panic(jsTypeError(vm, "需要字符串或字节数组"))
		}
		out.Set(reflect.ValueOf(jsBytes(data)))
	case typ.Kind() == reflect.String:
		out.SetString(value.String())
	case typ.Kind() == reflect.Bool:
		out.SetBool(value.ToBoolean())
	case typ.Kind() == reflect.Int, typ.Kind() == reflect.Int8, typ.Kind() == reflect.Int16,
		typ.Kind() == reflect.Int32, typ.Kind() == reflect.Int64:
		out.SetInt(value.ToInteger())
	default:
		if err := engineExportInto(vm, value, out.Addr().Interface()); err != nil {
			panic(jsTypeError(vm, "参数类型不匹配"))
		}
	}
	return out
}

// bridgeResult 处理 Go 返回值：末尾 error 非空转异常，其余取第一个值。
func bridgeResult(vm *jsRuntime, results []reflect.Value) jsValue {
	if count := len(results); count > 0 && results[count-1].Type() == errorType {
		if failure := results[count-1]; !failure.IsNil() {
			panic(failure.Interface().(error))
		}
		results = results[:count-1]
	}
	if len(results) == 0 {
		return jsUndefined()
	}
	return jsToValue(vm, results[0].Interface())
}
