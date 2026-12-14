package core

import (
	"encoding/json"
	"testing"
)

// drain 解析当前队列，便于断言。
func drainEvents(t *testing.T) []nativeEvent {
	t.Helper()
	var events []nativeEvent
	if err := json.Unmarshal([]byte(DrainEvents()), &events); err != nil {
		t.Fatalf("事件队列应返回合法 JSON：%v", err)
	}
	return events
}

func TestDrainEventsReturnsEmptyArrayWhenIdle(t *testing.T) {
	resetNativeEvents()
	if got := DrainEvents(); got != "[]" {
		t.Fatalf("空队列应返回 []，得到 %s", got)
	}
}

func TestEmitThenDrainReturnsEventsInOrder(t *testing.T) {
	resetNativeEvents()
	emitNativeEvent(nativeEvent{Kind: eventKindSource, Source: "a", OK: true, Done: 1, Total: 2})
	emitNativeEvent(nativeEvent{Kind: eventKindSource, Source: "b", OK: false, Error: "超时", Done: 2, Total: 2})

	events := drainEvents(t)
	if len(events) != 2 {
		t.Fatalf("应取回 2 条事件，得到 %d", len(events))
	}
	if events[0].Source != "a" || events[1].Source != "b" {
		t.Fatalf("事件顺序应与推送一致，得到 %s → %s", events[0].Source, events[1].Source)
	}
	if events[0].Seq >= events[1].Seq {
		t.Fatalf("序号应递增，得到 %d → %d", events[0].Seq, events[1].Seq)
	}
	if events[1].Error != "超时" || events[1].OK {
		t.Fatalf("失败事件应带上原因，得到 %+v", events[1])
	}
	// 取走即清空：第二次轮询不该再看到同一批。
	if again := drainEvents(t); len(again) != 0 {
		t.Fatalf("队列应已清空，仍有 %d 条", len(again))
	}
}

// 没人取走的事件不能无限堆积：超出上限时丢最旧的。
func TestEventQueueDropsOldestBeyondCap(t *testing.T) {
	resetNativeEvents()
	for index := 0; index < nativeEventQueueMax+10; index++ {
		emitNativeEvent(nativeEvent{Kind: eventKindSource, Source: "s", Done: index})
	}
	events := drainEvents(t)
	if len(events) != nativeEventQueueMax {
		t.Fatalf("队列应封顶 %d 条，得到 %d", nativeEventQueueMax, len(events))
	}
	if events[0].Done != 10 {
		t.Fatalf("应丢掉最旧的 10 条，首条 Done 应为 10，得到 %d", events[0].Done)
	}
}

// groupId 让前端只认自己这一轮：换源/聚合事件必须带得上。
func TestEventsCarryGroupID(t *testing.T) {
	resetNativeEvents()
	emitNativeEvent(nativeEvent{Kind: eventKindCandidate, GroupID: "xs-1", Source: "a"})
	if events := drainEvents(t); len(events) != 1 || events[0].GroupID != "xs-1" {
		t.Fatalf("事件应保留 groupId，得到 %+v", events)
	}
}
