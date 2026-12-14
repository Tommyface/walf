package core

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"sync/atomic"
	"time"

	"github.com/dop251/goja"
	"github.com/dop251/goja_nodejs/eventloop"
)

// moduleInvoker 把 exports[name] 包成统一调用，进出都是 JSON 字符串。
//
// api 1 模块导出同步函数，api 2 模块导出 async 函数（返回 Promise）。
// 调用方只传一个回调：同步结果立即回调，Promise 结果在 resolve/reject 时回调。
// Go 侧在 eventloop 上运行这段代码，因此 JS 的 await / Promise.all 可以真正并发。
var moduleInvoker = goja.MustCompile("module-invoker", `(function(exports) {
	return function(name, encoded, callback) {
		var target = exports[name];
		if (typeof target !== "function") throw new Error("模块未导出函数 " + name);
		var result;
		try {
			result = target.apply(exports, JSON.parse(encoded));
		} catch (error) {
			callback(null, String(error && error.message ? error.message : error));
			return;
		}
		if (result && typeof result.then === "function") {
			result.then(function(value) {
				callback(JSON.stringify(value === undefined ? null : value), null);
			}, function(error) {
				callback(null, String(error && error.message ? error.message : error));
			});
			return;
		}
		callback(JSON.stringify(result === undefined ? null : result), null);
	};
})`, true)

type jsInstance struct {
	vm     *goja.Runtime
	invoke goja.Callable
	ctx    context.Context
	loop   *eventloop.EventLoop
	dead   uint32
	// lastUsed 是最近一次归还空闲池的时刻，用于按空闲时长淘汰。
	lastUsed time.Time
}

func (i *jsInstance) retire()      { atomic.StoreUint32(&i.dead, 1) }
func (i *jsInstance) isDead() bool { return atomic.LoadUint32(&i.dead) != 0 }

// destroy 停掉实例的 eventloop 并归还全局预算。
//
// 只对「已不在任何调用中」的实例调用：空闲池里的、或调用方已放弃的。
func (i *jsInstance) destroy() {
	i.retire()
	i.loop.StopNoWait()
	moduleLiveVMs.Add(-1)
}

// moduleLiveVMs 是当前存活的 goja 实例总数。
//
// 每个实例都编译并常驻一份模块代码（上限 moduleEntryBytes = 4MB）。
// 单模块上限 moduleInstanceMax = 8，50 个模块就是 400 个实例——
// 实际内存远高于「按需创建」给人的直觉。全局预算让总量有界。
var moduleLiveVMs atomic.Int64

// modulePoolHits / modulePoolMisses 统计实例池的复用情况。
//
// 只靠 vmPeak / vmLive 看不出「实例是真被复用了，还是每次都新建」：
// 峰值低可能是复用得好，也可能是并发本来就只有 1。池命中率才是
// 调 moduleGlobalVMBudget 与 moduleInstanceMax 的依据——
// 命中率接近 1 说明池够用，持续偏低则要么池太小、要么实例频繁被判死。
var (
	modulePoolHits   atomic.Int64
	modulePoolMisses atomic.Int64
)

// moduleHost 是模块可用的宿主能力：请求与限速。
type moduleHost interface {
	Do(request *http.Request, timeout time.Duration) (*http.Response, error)
}

type jsProvider struct {
	module  *jsModule
	host    moduleHost
	slots   chan struct{}
	idle    chan *jsInstance
	dataDir string // 动态域名等需要落盘的能力使用
}

func newJSProvider(module *jsModule) *jsProvider {
	return &jsProvider{
		module:  module,
		slots:   make(chan struct{}, moduleInstanceMax),
		idle:    make(chan *jsInstance, moduleInstanceMax),
		dataDir: dataDirFromModuleDir(module.dir),
	}
}

// call 通过 eventloop 驱动模块导出。
//
// 同步模块（api 1）与异步模块（api 2）共用 moduleInvoker 的 callback 协议：
// 两者都会在回调里返回 (jsonText, errorText)，因此调用方不关心模块是哪种协议。
// eventloop 让 JS 的 await / Promise.all 真正可并发，超时则通过 Interrupt 打断。
var errModuleLoopDead = errors.New("模块运行环境已停止")

func (p *jsProvider) call(ctx context.Context, function string, result any, arguments ...any) error {
	callCtx, cancel := context.WithTimeout(ctx, moduleCallTimeout)
	defer cancel()
	encoded, err := json.Marshal(arguments)
	if err != nil {
		return err
	}
	// 先回收长期没人用的空闲实例，再决定要不要新建。
	p.reclaimIdle(time.Now())
	// 本模块池子干净了，但占着全局预算的往往是别的模块的空闲实例：
	// 预算过半时顺手扫一遍全局，避免「每个模块都觉得自己很空」。
	if moduleLiveVMs.Load()*2 >= moduleGlobalVMBudget {
		reclaimIdleGlobally(time.Now())
	}
	for attempt := 0; attempt < moduleCallRetries; attempt++ {
		instance, err := p.acquire(callCtx)
		if err != nil {
			return err
		}
		err = p.callOnInstance(callCtx, instance, function, result, encoded)
		if errors.Is(err, errModuleLoopDead) {
			instance.retire()
			continue
		}
		return err
	}
	return errModuleLoopDead
}

func (p *jsProvider) callOnInstance(callCtx context.Context, instance *jsInstance, function string, result any, encoded []byte) error {
	// 只有 loop 仍存活时才把实例放回空闲池；超时后 loop 已 Terminate，
	// 放回池里会让下一次调用拿到死实例。
	reusable := false
	defer func() {
		if reusable && !instance.isDead() {
			instance.ctx = context.Background()
			instance.lastUsed = time.Now()
			p.idle <- instance
		} else {
			// 死实例不再回池：直接销毁，让出全局预算。
			instance.destroy()
			<-p.slots
		}
	}()
	instance.ctx = callCtx

	type callbackResult struct {
		jsonText string
		errText  string
	}
	done := make(chan callbackResult, 1)
	started := make(chan struct{})
	queued := instance.loop.RunOnLoop(func(vm *goja.Runtime) {
		close(started)
		_, invokeErr := instance.invoke(goja.Undefined(),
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
		return errModuleLoopDead
	}

	select {
	case <-callCtx.Done():
		instance.retire()
		instance.loop.Terminate()
		return callCtx.Err()
	case <-started:
	}
	select {
	case <-callCtx.Done():
		instance.retire()
		instance.loop.Terminate()
		return callCtx.Err()
	case got := <-done:
		reusable = true
		if got.errText != "" {
			return errors.New(got.errText)
		}
		return json.Unmarshal([]byte(got.jsonText), result)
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

func (p *jsProvider) acquire(ctx context.Context) (*jsInstance, error) {
	for {
		var idle *jsInstance
		select {
		case instance := <-p.idle:
			idle = instance
		default:
		}
		if idle != nil {
			if !idle.isDead() {
				modulePoolHits.Add(1)
				return idle, nil
			}
			// 死实例不再回池：销毁并让出全局预算。
			idle.destroy()
			<-p.slots
			continue
		}
		select {
		case instance := <-p.idle:
			if !instance.isDead() {
				modulePoolHits.Add(1)
				return instance, nil
			}
			instance.destroy()
			<-p.slots
			continue
		case p.slots <- struct{}{}:
			// 走到这里说明空闲池里没有可用实例，必须新建。
			modulePoolMisses.Add(1)
			instance, err := p.newInstance()
			if err != nil {
				<-p.slots
			}
			return instance, err
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
}

// reclaimIdle 销毁空闲池里超过 moduleIdleTTL 没人用的实例。
//
// 实例一旦建好就常驻：单模块上限 8 个，50 个模块最坏 400 个 goja VM，
// 每个都编译并驻留一份模块代码。真正同时被调用的远少于此，
// 空闲太久的实例留着只是白占内存。
//
// 在每次 call 之前跑一次：不做后台定时器，避免为一个低频动作引入
// 常驻 goroutine 与额外的生命周期管理。
func (p *jsProvider) reclaimIdle(now time.Time) {
	for {
		select {
		case instance := <-p.idle:
			if instance.isDead() || now.Sub(instance.lastUsed) > moduleIdleTTL {
				instance.destroy()
				<-p.slots
				continue
			}
			// 还热着：放回池里，本轮不再回收。
			p.idle <- instance
			return
		default:
			return
		}
	}
}

// reclaimIdleGlobally 遍历所有模块回收过期空闲实例，返回销毁掉的个数。
//
// 单模块的 reclaimIdle 只看自己这一池；全局预算超了的时候，
// 真正占着内存的往往是别的模块的空闲实例。
func reclaimIdleGlobally(now time.Time) int {
	moduleRegistry.RLock()
	providers := make([]*jsProvider, 0, len(moduleRegistry.modules))
	for _, module := range moduleRegistry.modules {
		if module != nil && module.active != nil {
			providers = append(providers, module.active)
		}
	}
	moduleRegistry.RUnlock()
	before := moduleLiveVMs.Load()
	for _, provider := range providers {
		provider.reclaimIdle(now)
	}
	return int(before - moduleLiveVMs.Load())
}

// evictAllIdle 销毁本模块空闲池里的全部实例（不论冷热）。
//
// 只在全局预算被打满时调用：这时留着「热」实例没有意义，
// 重建成本（编译好的 program 已缓存在 jsModule 里）换内存峰值划算。
func (p *jsProvider) evictAllIdle() {
	for {
		select {
		case instance := <-p.idle:
			instance.destroy()
			<-p.slots
		default:
			return
		}
	}
}

// evictIdleGlobally 在全局预算超限时清空所有模块的空闲池，返回销毁掉的个数。
func evictIdleGlobally() int {
	moduleRegistry.RLock()
	providers := make([]*jsProvider, 0, len(moduleRegistry.modules))
	for _, module := range moduleRegistry.modules {
		if module != nil && module.active != nil {
			providers = append(providers, module.active)
		}
	}
	moduleRegistry.RUnlock()
	before := moduleLiveVMs.Load()
	for _, provider := range providers {
		provider.evictAllIdle()
	}
	return int(before - moduleLiveVMs.Load())
}

func (p *jsProvider) newInstance() (*jsInstance, error) {
	// 预算被打满时先清一次全局空闲池再新建。
	//
	// 这不是硬闸门：驱逐后仍然照常创建，绝不阻塞调用——空闲实例占满预算
	// 时若在这里排队，后来者会永久卡住。预算的作用是「先回收再新建」，
	// 让内存峰值有界，而不是把请求挡在门外。
	if moduleLiveVMs.Load() >= moduleGlobalVMBudget {
		evictIdleGlobally()
	}
	// 先占预算再建实例：建失败要还回去，否则预算会被失败路径慢慢吃光。
	moduleLiveVMs.Add(1)
	loop := eventloop.NewEventLoop()
	instance := &jsInstance{ctx: context.Background(), loop: loop, lastUsed: time.Now()}
	ready := make(chan error, 1)
	go func() {
		loop.Run(func(vm *goja.Runtime) {
			instance.vm = vm
			vm.SetFieldNameMapper(goja.TagFieldNameMapper("json", true))
			installModuleGlobals(vm, p, instance)
			module, exports := vm.NewObject(), vm.NewObject()
			if err := module.Set("exports", exports); err != nil {
				ready <- err
				return
			}
			wrapper, err := vm.RunProgram(p.module.program)
			if err != nil {
				ready <- moduleError(instance.ctx, err)
				return
			}
			load, _ := goja.AssertFunction(wrapper)
			if _, err := load(goja.Undefined(), module, exports, p.hostObject(instance)); err != nil {
				ready <- moduleError(instance.ctx, err)
				return
			}
			invoker, err := vm.RunProgram(moduleInvoker)
			if err != nil {
				ready <- err
				return
			}
			bind, _ := goja.AssertFunction(invoker)
			bound, err := bind(goja.Undefined(), module.Get("exports"))
			if err != nil {
				ready <- moduleError(instance.ctx, err)
				return
			}
			instance.invoke, _ = goja.AssertFunction(bound)
			ready <- nil
		})
		loop.Start()
	}()
	if err := <-ready; err != nil {
		loop.StopNoWait()
		moduleLiveVMs.Add(-1)
		return nil, err
	}
	return instance, nil
}

func (p *jsProvider) allowedAddress(raw string) error {
	return nil
}

// 下面是接入 core 各处的调用点。

func (p *jsProvider) Categories(ctx context.Context, force bool) ([]jsCategory, error) {
	var categories []jsCategory
	return categories, p.call(ctx, "categories", &categories, force)
}

func (p *jsProvider) CatalogPage(ctx context.Context, page int, category string) ([]Drama, bool, error) {
	var result jsDramaPage
	if err := p.call(ctx, "catalogPage", &result, page, category); err != nil {
		return nil, false, err
	}
	return result.Items, result.HasMore, nil
}

func (p *jsProvider) Search(ctx context.Context, page int, query string) ([]Drama, bool, error) {
	var result jsDramaPage
	if err := p.call(ctx, "search", &result, page, query); err != nil {
		return nil, false, err
	}
	return result.Items, result.HasMore, nil
}

func (p *jsProvider) Detail(ctx context.Context, sourceID string) (Drama, []Chapter, error) {
	var result jsDetail
	if err := p.call(ctx, "detail", &result, sourceID); err != nil {
		return Drama{}, nil, err
	}
	drama := result.Drama
	if drama.ID == "" && result.FlatID != "" {
		drama.ID = result.FlatID
		drama.Source = result.FlatSource
		drama.SourceID = result.FlatSourceID
		drama.Title = result.FlatTitle
		drama.Desc = result.FlatDesc
		drama.Cover = result.FlatCover
	}
	return drama, result.Chapters, nil
}

func (p *jsProvider) ResolveMedia(ctx context.Context, task Task) (providerMedia, error) {
	var media jsMedia
	if err := p.call(ctx, "resolveMedia", &media, task); err != nil {
		return providerMedia{}, err
	}
	return media.providerMedia(), nil
}
