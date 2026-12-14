package core

import (
	"context"
	"errors"
	"strings"
	"sync"
	"time"
)

// 按源熔断：连续失败的源直接跳过一轮聚合，不再占用并发名额与 30 秒超时预算。
//
// 为什么需要它：
// 聚合是「N 路源并发取数」，一个挂掉的源会占住一个 worker 名额直到超时。
// 源一多，挂掉的那几个会把 aggregateWorkers() 给出的名额吃光，
// 健康的源排在队里等，用户看到的是「整页都慢」——单源故障拖垮全局。
//
// 为什么不在 network_limiter 上做：
// requestLimiter 已经管 per-source 串行间隔与 per-host backoff（403/429/Cf-Mitigated），
// 但它按 host 退避，不按源统计「这个源整体还能不能用」。backoff 触发时源并没有
// 熔断，下一轮聚合照样会去试，照样占名额。
//
// 统计口径为什么是聚合路径而不是健康探测：
// checkSource 是用户主动点「检测」才跑的诊断路径，样本稀疏且带主观选择。
// 熔断要拦的是日常聚合（aggregateCatalogOnce），失败样本必须来自那里。

const (
	// sourceBreakerThreshold 是连续失败多少次后打开熔断。
	//
	// 取 3：Runner 内部已有 Attempts=2 的重试，一次聚合失败代表「两次尝试都挂了」。
	// 再叠 3 轮聚合，等于连续 6 次底层失败——偶发抖动不会误开。
	sourceBreakerThreshold = 3
	// sourceBreakerOpenFor 是熔断保持打开的时长，到期后进入半开。
	//
	// 取 2 分钟：比单源超时（30 秒）长一个量级，足以让「挂掉的源」不再每轮拖时间；
	// 又远小于用户能忍受的恢复延迟，源修好后一两分钟就能自动回来。
	sourceBreakerOpenFor = 2 * time.Minute
	// sourceBreakerHalfOpenMax 是半开期间最多放行的探测次数。
	//
	// 取 1：半开的意义是「试探一次」，并发放多个会退化成全量重试。
	sourceBreakerHalfOpenMax = 1
)

// sourceBreakerState 是单个源的熔断状态。
type sourceBreakerState int

const (
	breakerClosed sourceBreakerState = iota
	breakerOpen
	breakerHalfOpen
)

// errSourceBreakerOpen 表示该源熔断打开，本次调用被 fail-fast 跳过。
var errSourceBreakerOpen = errors.New("该站源连续失败，暂时熔断")

// sourceBreaker 是单个源的熔断器。
type sourceBreaker struct {
	mu          sync.Mutex
	state       sourceBreakerState
	consecutive int
	openedAt    time.Time
	// halfOpenInFlight 记录半开期间已经放行的探测数。
	halfOpenInFlight int
}

// sourceBreakers 按源保存熔断器，进程内单例。
//
// 不随引擎实例走：熔断状态描述的是「这个源现在能不能用」，与哪个引擎实例无关；
// 放进程级可以避免测试之间靠新建引擎绕过状态（测试用 resetSourceBreakers 清场）。
var sourceBreakers = struct {
	sync.Mutex
	items map[string]*sourceBreaker
}{items: map[string]*sourceBreaker{}}

// breakerFor 返回该源的熔断器，按需创建。
func breakerFor(source string) *sourceBreaker {
	sourceBreakers.Lock()
	defer sourceBreakers.Unlock()
	if sourceBreakers.items == nil {
		sourceBreakers.items = map[string]*sourceBreaker{}
	}
	if item, ok := sourceBreakers.items[source]; ok {
		return item
	}
	item := &sourceBreaker{}
	sourceBreakers.items[source] = item
	return item
}

// resetSourceBreakers 清空全部熔断状态，仅供测试使用。
func resetSourceBreakers() {
	sourceBreakers.Lock()
	defer sourceBreakers.Unlock()
	sourceBreakers.items = map[string]*sourceBreaker{}
}

// sourceBreakerOpen 判断该源当前是否应当被跳过（fail-fast）。
//
// 返回 true 时调用方应当直接放弃本次取数，不再占用 worker 名额。
// 半开期间放行有限次探测：放行的那一次要真正跑，失败则立刻回到打开。
func sourceBreakerOpen(source string) bool {
	item := breakerFor(source)
	item.mu.Lock()
	defer item.mu.Unlock()
	switch item.state {
	case breakerClosed:
		return false
	case breakerOpen:
		if time.Since(item.openedAt) < sourceBreakerOpenFor {
			return true
		}
		// 到期转半开，本次放行一次探测。
		item.state = breakerHalfOpen
		item.halfOpenInFlight = 1
		return false
	case breakerHalfOpen:
		// 半开期间只放行 sourceBreakerHalfOpenMax 次探测，其余仍然跳过。
		if item.halfOpenInFlight >= sourceBreakerHalfOpenMax {
			return true
		}
		item.halfOpenInFlight++
		return false
	}
	return false
}

// sourceBreakerRecord 把一次取数结果计入熔断统计。
//
// 只有「源本身坏了」才计失败，以下情况不计：
//   - context.Canceled：用户切分类/退出页面导致的主动取消，不是源的问题；
//   - 熔断自身抛出的 errSourceBreakerOpen：被跳过的调用不该反过来加罪，
//     否则熔断会自我强化、永不恢复；
//   - 模块未导出 search：它不参与搜索，不是故障。
//
// 成功一次即完全复位：熔断看的是「连续」失败，中间成功过就不该累积。
func sourceBreakerRecord(source string, err error) {
	if err == nil {
		item := breakerFor(source)
		item.mu.Lock()
		item.state, item.consecutive, item.halfOpenInFlight = breakerClosed, 0, 0
		item.mu.Unlock()
		return
	}
	if !countsAsSourceFailure(err) {
		return
	}
	item := breakerFor(source)
	item.mu.Lock()
	defer item.mu.Unlock()
	item.consecutive++
	if item.state == breakerHalfOpen {
		// 半开探测失败：立刻回到打开并重新计时。
		item.state, item.openedAt, item.halfOpenInFlight = breakerOpen, time.Now(), 0
		return
	}
	if item.consecutive >= sourceBreakerThreshold {
		item.state, item.openedAt, item.halfOpenInFlight = breakerOpen, time.Now(), 0
	}
}

// countsAsSourceFailure 判断一次错误是否应计入「源故障」。
func countsAsSourceFailure(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, errSourceBreakerOpen) {
		return false
	}
	// 用户主动取消：切分类、退出页面、换源都会触发，绝不能算源坏了。
	if errors.Is(err, context.Canceled) {
		return false
	}
	// 模块没实现 search 导出：它不参与搜索，这是能力缺失不是故障。
	if isMissingSearchError(err) {
		return false
	}
	// 单源超时（Fanout 给的 30 秒 perTask）算源故障：响应不了就是响应不了。
	// 父 ctx 的整页超时同样会表现成 DeadlineExceeded，这里无法区分二者，
	// 统一计为失败——保守方向是「多算一次失败」，而连续 3 轮的门槛足以
	// 滤掉偶发的整页超时。
	return true
}

// sourceBreakerSnapshot 返回熔断器当前状态，供诊断与测试观察。
func sourceBreakerSnapshot(source string) (state sourceBreakerState, consecutive int) {
	item := breakerFor(source)
	item.mu.Lock()
	defer item.mu.Unlock()
	return item.state, item.consecutive
}

// sourceBreakerOpenSources 返回当前处于打开状态的源名，用于诊断导出。
func sourceBreakerOpenSources() []string {
	sourceBreakers.Lock()
	names := make([]string, 0, len(sourceBreakers.items))
	for name, item := range sourceBreakers.items {
		item.mu.Lock()
		open := item.state == breakerOpen
		item.mu.Unlock()
		if open {
			names = append(names, name)
		}
	}
	sourceBreakers.Unlock()
	// 保持稳定顺序，便于诊断页与测试比对。
	for i := 1; i < len(names); i++ {
		for j := i; j > 0 && strings.Compare(names[j-1], names[j]) > 0; j-- {
			names[j-1], names[j] = names[j], names[j-1]
		}
	}
	return names
}
