package core

import (
	"encoding/json"
	"sync"
)

// 跨 FFI 的进度事件通道。
//
// 聚合与换源是「多路源陆续返回」的过程，但 IPC 是同步 JSON：
// 调用方只能等全部源跑完，才一次性拿到一个完整结果。50 个源时这意味着
// 几分钟转圈、没有任何反馈。事件通道把每路源的完成情况排队，Dart 侧
// 在请求进行期间轮询取走，边到边铺卡。
//
// 为什么是轮询而不是回调：FFI 回调要从 Go 的后台 goroutine 跳进 Dart 的
// isolate，跨线程的回调注册与生命周期管理远比一个队列难验证。
// 轮询的代价是每次一个空数组的 JSON，可忽略。

// 事件类型：前端按 kind 取用对应字段。
const (
	// eventKindSource 表示一路聚合源返回了内容（或失败）。
	eventKindSource = "source"
	// eventKindCandidate 表示一个换源候选补完了详情与可播性探测。
	eventKindCandidate = "candidate"
	// eventKindDone 表示整轮取数结束，前端可以停掉轮询。
	eventKindDone = "done"
	// eventKindProgress 是模块自己上报的细粒度进度（host.reportProgress）。
	//
	// 与 eventKindSource 的区别：source 是「这一路源整体返回了」，由宿主
	// 产生；progress 是「这个源内部解析到第几条」，由模块产生。前者驱动
	// 列表铺卡，后者只驱动进度文案，所以单独一种 kind，不混用 done/total。
	eventKindProgress = "progress"
)

// nativeEventQueueMax 是队列上限。
//
// 进度事件只对「正在看的人」有意义：没人取走的旧事件攒着不丢，
// 只会让内存无界增长。超出上限时丢最旧的。
const nativeEventQueueMax = 512

// nativeEvent 是一条进度事件。
type nativeEvent struct {
	Seq  int64  `json:"seq"`
	Kind string `json:"kind"`
	// GroupID 让前端只认自己这一轮的事件：切分类/切视图后旧轮的
	// 增量不该再往新列表里铺。
	GroupID string `json:"groupId,omitempty"`
	Source  string `json:"source,omitempty"`
	OK      bool   `json:"ok"`
	Error   string `json:"error,omitempty"`
	// Done / Total 是本轮进度，前端拼「3/12 个源已返回」。
	Done  int `json:"done"`
	Total int `json:"total"`
	// Message 是模块上报进度时附带的说明（kind=progress 时可能有值）。
	Message string `json:"message,omitempty"`
	// Items 是这一路源贡献的聚合卡片（kind=source）。
	Items []nativeAggregateItem `json:"items,omitempty"`
	// Candidates 是补全完的换源候选（kind=candidate）。
	Candidates []crossSourceCandidate `json:"candidates,omitempty"`
}

var nativeEventBus = struct {
	mu    sync.Mutex
	seq   int64
	queue []nativeEvent
}{}

// emitNativeEvent 往队列尾部追加一条事件。
func emitNativeEvent(event nativeEvent) {
	nativeEventBus.mu.Lock()
	defer nativeEventBus.mu.Unlock()
	nativeEventBus.seq++
	event.Seq = nativeEventBus.seq
	nativeEventBus.queue = append(nativeEventBus.queue, event)
	if overflow := len(nativeEventBus.queue) - nativeEventQueueMax; overflow > 0 {
		nativeEventBus.queue = append([]nativeEvent(nil), nativeEventBus.queue[overflow:]...)
	}
}

// DrainEvents 取走并清空当前队列，返回 JSON 数组。
//
// FFI 侧导出为 DuanjuPollEvents：调用方在请求进行期间轮询它，
// 拿到的就是「上次轮询之后新发生的事」。
func DrainEvents() string {
	nativeEventBus.mu.Lock()
	pending := nativeEventBus.queue
	nativeEventBus.queue = nil
	nativeEventBus.mu.Unlock()
	if len(pending) == 0 {
		return "[]"
	}
	body, err := json.Marshal(pending)
	if err != nil {
		return "[]"
	}
	return string(body)
}

// resetNativeEvents 清空队列。测试用，生产路径不调用。
func resetNativeEvents() {
	nativeEventBus.mu.Lock()
	nativeEventBus.queue = nil
	nativeEventBus.mu.Unlock()
}
