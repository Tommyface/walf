package core

import (
	"context"
	"testing"
)

// 代次隔离：同一 session 的新请求必须取消旧请求，旧请求的 ctx 不能再继续联网。
func TestAggregateReadGenerationCancelsPrevious(t *testing.T) {
	engine := &nativeEngine{}
	first := nativeInput{Action: "aggregate", Session: "own:aggregate-a", Sequence: 1}
	ctx1, finish1, err := engine.beginRead(context.Background(), first)
	if err != nil {
		t.Fatalf("首个请求应成功: %v", err)
	}
	defer finish1()

	second := nativeInput{Action: "aggregate", Session: "own:aggregate-a", Sequence: 2}
	ctx2, finish2, err := engine.beginRead(context.Background(), second)
	if err != nil {
		t.Fatalf("第二个请求应成功: %v", err)
	}
	defer finish2()

	select {
	case <-ctx1.Done():
	default:
		t.Fatal("旧代次的 ctx 应已被取消")
	}
	select {
	case <-ctx2.Done():
		t.Fatal("新代次的 ctx 不应被取消")
	default:
	}

	// 回退的代次必须被拒绝，防止乱序响应覆盖新结果。
	stale := nativeInput{Action: "aggregate", Session: "own:aggregate-a", Sequence: 1}
	if _, _, err := engine.beginRead(context.Background(), stale); err == nil {
		t.Fatal("旧 sequence 应被拒绝")
	}
}

func TestAggregateCancelReadReleasesInFlight(t *testing.T) {
	engine := &nativeEngine{}
	input := nativeInput{Action: "aggregate", Session: "own:aggregate-b", Sequence: 5}
	ctx, finish, err := engine.beginRead(context.Background(), input)
	if err != nil {
		t.Fatalf("请求应成功: %v", err)
	}
	defer finish()

	engine.cancelRead(input)
	select {
	case <-ctx.Done():
	default:
		t.Fatal("cancelRead 应取消在途请求")
	}
}
