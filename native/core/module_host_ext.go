package core

import (
	"context"
	"errors"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/dop251/goja"
)

// 本文件补齐 host 的七项「宿主知道得更准」的能力：
//
//	catalogContext / isKnown / reportProgress / reserve /
//	resolveRedirects / retries / maxPages
//
// 这些信息如果让模块自己维护，就会变成每个模块各写一遍、口径还各不相同：
// 翻到第几页宿主最清楚，某个 id 本轮给过没有宿主最清楚，某个域名是不是正在
// 退避也只有限速器知道。放在宿主侧统一回答，模块才能只写解析。

// moduleInvocation 是单次模块调用的上下文。
//
// 只由 call 在派发前写入、在 JS 回调里读，且读写都发生在同一个 eventloop
// 线程上，因此不需要加锁（跨实例并发时各实例有自己的那份）。
type moduleInvocation struct {
	Action   string
	Page     int
	Category string
	Query    string
	SourceID string
}

// moduleInvocationFor 从导出函数名与实际入参推导调用上下文。
//
// 参数是 call 里已编码好的那份原始 Go 值，不走 JSON 回解——回解会把
// 数字统统变成 float64，还得再猜一次类型。
func moduleInvocationFor(action string, args []any) moduleInvocation {
	invocation := moduleInvocation{Action: action}
	switch action {
	case "catalogPage":
		if len(args) > 0 {
			invocation.Page = intArgument(args[0])
		}
		if len(args) > 1 {
			invocation.Category = stringArgument(args[1])
		}
	case "search":
		if len(args) > 0 {
			invocation.Page = intArgument(args[0])
		}
		if len(args) > 1 {
			invocation.Query = stringArgument(args[1])
		}
	case "detail":
		if len(args) > 0 {
			invocation.SourceID = stringArgument(args[0])
		}
	case "resolveMedia":
		if len(args) > 0 {
			if task, ok := args[0].(Task); ok {
				invocation.SourceID = task.DramaID
			}
		}
	}
	return invocation
}

func intArgument(value any) int {
	switch typed := value.(type) {
	case int:
		return typed
	case int64:
		return int(typed)
	case float64:
		return int(typed)
	}
	return 0
}

func stringArgument(value any) string {
	text, _ := value.(string)
	return text
}

// jsCatalogContext 是 host.catalogContext() 的返回值。
type jsCatalogContext struct {
	Action    string `json:"action"`
	Page      int    `json:"page"`
	Category  string `json:"category,omitempty"`
	Query     string `json:"query,omitempty"`
	SourceID  string `json:"sourceId,omitempty"`
	Aggregate bool   `json:"aggregate"`
	GroupID   string `json:"groupId,omitempty"`
}

// aggregateGroupKey 把聚合轮次的 groupId 透传到模块调用里。
//
// 模块上报进度时要带上它，前端才能只认自己这一轮的事件：切分类后旧轮
// 的进度不该再盖到新列表上。
type aggregateGroupKey struct{}

func withAggregateGroup(ctx context.Context, groupID string) context.Context {
	if strings.TrimSpace(groupID) == "" {
		return ctx
	}
	return context.WithValue(ctx, aggregateGroupKey{}, groupID)
}

func aggregateGroupFrom(ctx context.Context) string {
	groupID, _ := ctx.Value(aggregateGroupKey{}).(string)
	return groupID
}

// moduleSeenMax 是本轮已见 id 的登记上限。
//
// 一页 30 条、翻到 50 页也就 1500 条，4096 足够覆盖正常翻页；超出说明
// 模块在无限翻页，这时清掉旧的一半而不是无限增长——isKnown 退化成
// 「最近 2000 条里见过没有」，仍然可用，但内存有界。
const moduleSeenMax = 4096

// moduleSeenSet 记录本轮目录/搜索已经返回过哪些 id。
//
// 模块自己也能维护，但它拿不到「宿主这一轮从哪里开始」的边界：用户切了
// 分类、或者换了一次搜索词，模块并没办法知道该清空。宿主在 page<=1 时
// 重置，口径才统一。
type moduleSeenSet struct {
	mu    sync.Mutex
	seen  map[string]struct{}
	order []string
}

func (set *moduleSeenSet) reset() {
	set.mu.Lock()
	set.seen = nil
	set.order = nil
	set.mu.Unlock()
}

func (set *moduleSeenSet) add(ids []string) {
	if len(ids) == 0 {
		return
	}
	set.mu.Lock()
	defer set.mu.Unlock()
	if set.seen == nil {
		set.seen = make(map[string]struct{}, len(ids))
	}
	for _, id := range ids {
		if id == "" {
			continue
		}
		if _, exists := set.seen[id]; exists {
			continue
		}
		set.seen[id] = struct{}{}
		set.order = append(set.order, id)
	}
	if overflow := len(set.order) - moduleSeenMax; overflow > 0 {
		// 一次性砍掉前半段：逐条淘汰每次都要搬切片，翻页越深越慢。
		for _, id := range set.order[:overflow] {
			delete(set.seen, id)
		}
		set.order = append([]string(nil), set.order[overflow:]...)
	}
}

func (set *moduleSeenSet) has(id string) bool {
	set.mu.Lock()
	defer set.mu.Unlock()
	_, exists := set.seen[id]
	return exists
}

// recordSeen 登记本轮已返回的 id。
//
// 只登记宿主真正收下的条目：模块问 isKnown 的目的就是判断要不要再塞一次，
// 用同一份事实回答才不会自相矛盾。
func (p *jsProvider) recordSeen(items []Drama) {
	if len(items) == 0 {
		return
	}
	ids := make([]string, 0, len(items))
	for _, item := range items {
		ids = append(ids, item.ID)
	}
	p.seen.add(ids)
}

// moduleProgressGap 是模块自定义进度的最小上报间隔。
//
// 解析器里一条循环调一次 reportProgress 是常见写法，50 条一页就是 50 条
// 事件。事件队列会按上限丢弃最旧的，但那会把真正重要的「某源返回了」
// 挤掉，所以在源头就压住。
const moduleProgressGap = 100 * time.Millisecond

// moduleProgressThrottle 保证进度单调且不过密。
type moduleProgressThrottle struct {
	mu       sync.Mutex
	last     time.Time
	lastDone int
}

// allow 判断这条进度该不该发出去。done 回退直接丢弃：进度条往回跳比
// 不刷新更让人困惑。
func (throttle *moduleProgressThrottle) allow(done int) bool {
	throttle.mu.Lock()
	defer throttle.mu.Unlock()
	now := time.Now()
	if done < throttle.lastDone {
		return false
	}
	if !throttle.last.IsZero() && now.Sub(throttle.last) < moduleProgressGap && done != throttle.lastDone {
		return false
	}
	throttle.last = now
	throttle.lastDone = done
	return true
}

// jsReserveRequest / jsReserveResult 是 host.reserve 的入参与返回。
type jsReserveRequest struct {
	URL        string `json:"url"`
	Lane       string `json:"lane"`
	Background bool   `json:"background"`
}

type jsReserveResult struct {
	OK     bool   `json:"ok"`
	Host   string `json:"host"`
	Lane   string `json:"lane"`
	WaitMS int64  `json:"waitMs"`
	Reason string `json:"reason,omitempty"`
}

// jsRedirectResult 是 host.resolveRedirects 的返回值。
type jsRedirectResult struct {
	Final  string   `json:"final"`
	Chain  []string `json:"chain"`
	Status int      `json:"status"`
}

// modulePolicySource 是宿主下发站点策略的可选接口。
type modulePolicySource interface {
	ModulePolicy() (retries, maxPages int)
}

// moduleRedirectResolver 是宿主跟随重定向的可选接口。
type moduleRedirectResolver interface {
	ResolveRedirects(ctx context.Context, raw string, maxHops int, timeout time.Duration, background bool) (jsRedirectResult, error)
}

// moduleLimiterProbe 是宿主查询限流状态的可选接口。
type moduleLimiterProbe interface {
	ReserveInfo(ctx context.Context, raw, lane string, background bool) jsReserveResult
}

// moduleHostExtras 构造新增的能力成员。
//
// 单独成文件是为了不让 module_host.go 继续变长（已 434 行），也让这组
// 「新能力」与「早期扁平能力」在代码里能分得开。
func moduleHostExtras(p *jsProvider, instance *jsInstance) map[string]any {
	policy := func() (int, int) {
		if source, ok := p.host.(modulePolicySource); ok {
			return source.ModulePolicy()
		}
		return moduleCallRetries, defaultConfig().MaxPagesPerSort
	}

	return map[string]any{
		// catalogContext 回答「我现在这一跳是什么请求」。
		//
		// 模块常需要按页码决定用哪个接口、按分类决定传哪个参数，但导出
		// 函数拿到的只有 (page, category) 两个值，一旦内部拆了多个子函数
		// 就得一路透传。让宿主记住当前调用，子函数直接问即可。
		"catalogContext": func() jsCatalogContext {
			invocation := instance.invocation
			groupID := aggregateGroupFrom(instance.ctx)
			return jsCatalogContext{
				Action:    invocation.Action,
				Page:      invocation.Page,
				Category:  invocation.Category,
				Query:     invocation.Query,
				SourceID:  invocation.SourceID,
				Aggregate: groupID != "",
				GroupID:   groupID,
			}
		},
		// isKnown 回答「这个 id 本轮前面几页给过没有」。
		//
		// 只登记「宿主已经收下的条目」，不登记模块内部临时拼的：模块问
		// 这个问题的目的就是判断要不要再塞一次，宿主得用同一份事实回答。
		"isKnown": func(id string) bool {
			return p.seen.has(strings.TrimSpace(id))
		},
		// reportProgress 把模块自己的进度转成事件队列里的一条。
		//
		// 用 FunctionCall 而不是固定形参：message 是可选参数，固定形参在
		// 省略时会拿到字符串 "undefined"——模块少传一个参数就凭空多出一段
		// 乱码，这种坑没必要留给使用者。
		//
		// 不做成回调（宿主回调进 JS）是既有约束：跨 FFI 的回调生命周期
		// 难验证，事件轮询已经很成熟，这一条复用它。
		"reportProgress": func(call goja.FunctionCall) goja.Value {
			done := int(call.Argument(0).ToInteger())
			total := int(call.Argument(1).ToInteger())
			message := ""
			if len(call.Arguments) > 2 && !goja.IsUndefined(call.Argument(2)) {
				message = call.Argument(2).String()
			}
			if err := p.reportProgressEvent(instance.ctx, done, total, message); err != nil {
				panic(instance.vm.NewGoError(err))
			}
			return goja.Undefined()
		},
		// reserve 查询这一跳要不要现在发。
		//
		// 刻意做成「查询」而不是「持票」：真正的排队已经在 host.fetch 里
		// 由限速器完成，再让模块持一张票去消费，就要么在 goja 单线程上
		// 阻塞等票（await 永远推不动，直接死锁），要么给模块一条绕过并发
		// 上限的通道。这里只回答「该域名是否在退避、还要等多久」，模块据此
		// 放弃无效重试——那正是高防站被打死的原因。
		"reserve": func(request jsReserveRequest) jsReserveResult {
			probe, ok := p.host.(moduleLimiterProbe)
			if !ok {
				return jsReserveResult{OK: true, Lane: reserveLane(request)}
			}
			return probe.ReserveInfo(instance.ctx, request.URL, request.Lane, request.Background)
		},
		// resolveRedirects 跟随一次短链，返回最终地址与整条链。
		"resolveRedirects": func(raw string, maxHops int) (jsRedirectResult, error) {
			resolver, ok := p.host.(moduleRedirectResolver)
			if !ok {
				return jsRedirectResult{}, errors.New("当前宿主不支持解析重定向")
			}
			timeout := min(providerTimeout, moduleCallTimeout)
			return resolver.ResolveRedirects(instance.ctx, raw, maxHops, timeout, false)
		},
		// retries / maxPages 是站点策略下发：模块不该把「翻几页」「重试几次」
		// 写死在自己的代码里，用户在设置里调了就该生效。
		"retries": func() int {
			retries, _ := policy()
			return retries
		},
		"maxPages": func() int {
			_, maxPages := policy()
			return maxPages
		},
	}
}

// reportProgressEvent 校验并推送一条模块进度事件。
func (p *jsProvider) reportProgressEvent(ctx context.Context, done, total int, message string) error {
	if done < 0 || total < 0 {
		return errors.New("进度数值不能为负")
	}
	if total > 0 && done > total {
		done = total
	}
	if !p.progress.allow(done) {
		return nil
	}
	emitNativeEvent(nativeEvent{
		Kind:    eventKindProgress,
		Source:  p.module.manifest.ID,
		GroupID: aggregateGroupFrom(ctx),
		OK:      true,
		Done:    done,
		Total:   total,
		Message: strings.TrimSpace(message),
	})
	return nil
}

func reserveLane(request jsReserveRequest) string {
	if lane := strings.TrimSpace(request.Lane); lane != "" {
		return lane
	}
	if request.Background {
		return "background"
	}
	return "foreground"
}

// moduleReserveInfo 根据限速器的退避表回答「现在能不能发」。
func (d *Downloader) moduleReserveInfo(raw, lane string, background bool) jsReserveResult {
	result := jsReserveResult{OK: true, Lane: lane}
	parsed, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || parsed.Hostname() == "" {
		result.OK = false
		result.Reason = "地址无效"
		return result
	}
	result.Host = strings.ToLower(parsed.Hostname())
	if d.limiter == nil {
		return result
	}
	d.limiter.mu.Lock()
	backoff := d.limiter.backoffs[result.Host]
	if background || lane == "background" {
		backoff = d.limiter.backgroundBackoffs[result.Host]
	}
	d.limiter.mu.Unlock()
	if backoff == nil {
		return result
	}
	remaining := time.Until(backoff.until)
	if remaining <= 0 {
		return result
	}
	result.OK = false
	result.WaitMS = remaining.Milliseconds()
	result.Reason = backoff.Error()
	return result
}
