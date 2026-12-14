package cache

import (
	"fmt"
	"sync"
	"testing"
	"time"
)

func TestPutGetEvictsLeastRecentlyUsed(t *testing.T) {
	c := New[string, int](3, time.Minute)
	c.Put("a", 1)
	c.Put("b", 2)
	c.Put("c", 3)
	if _, ok := c.Get("a"); !ok {
		t.Fatal("a 应命中")
	}
	c.Put("d", 4)
	if _, ok := c.Get("b"); ok {
		t.Fatal("b 是最近最少使用的，应被淘汰")
	}
	for _, key := range []string{"a", "c", "d"} {
		if _, ok := c.Get(key); !ok {
			t.Fatalf("%s 应仍在缓存里", key)
		}
	}
	if got := c.Len(); got != 3 {
		t.Fatalf("容量 3 下条目数应为 3，得到 %d", got)
	}
}

func TestGetPromotesKey(t *testing.T) {
	c := New[string, int](2, time.Minute)
	c.Put("a", 1)
	c.Put("b", 2)
	if _, ok := c.Get("a"); !ok {
		t.Fatal("a 应命中")
	}
	c.Put("c", 3)
	if _, ok := c.Get("a"); !ok {
		t.Fatal("a 刚被访问过，不应被淘汰")
	}
	if _, ok := c.Get("b"); ok {
		t.Fatal("b 应被淘汰")
	}
}

func TestExpiry(t *testing.T) {
	c := New[string, int](4, 50*time.Millisecond)
	c.Put("a", 1)
	if _, ok := c.Get("a"); !ok {
		t.Fatal("未过期应命中")
	}
	time.Sleep(70 * time.Millisecond)
	if _, ok := c.Get("a"); ok {
		t.Fatal("过期后不应命中")
	}
	if got := c.Len(); got != 0 {
		t.Fatalf("过期项被读到后应立即移除，剩余 %d", got)
	}
}

func TestPurgeExpiredCounts(t *testing.T) {
	c := New[string, int](8, 30*time.Millisecond)
	for i := 0; i < 5; i++ {
		c.Put(fmt.Sprintf("k%d", i), i)
	}
	time.Sleep(50 * time.Millisecond)
	if removed := c.PurgeExpired(); removed != 5 {
		t.Fatalf("应清理 5 项，实际 %d", removed)
	}
	if c.Len() != 0 {
		t.Fatalf("清理后应为空")
	}
}

func TestZeroTTLNeverExpires(t *testing.T) {
	c := New[string, int](2, 0)
	c.Put("a", 1)
	time.Sleep(20 * time.Millisecond)
	if _, ok := c.Get("a"); !ok {
		t.Fatal("ttl=0 表示永不过期")
	}
	if removed := c.PurgeExpired(); removed != 0 {
		t.Fatalf("永不过期的缓存不该被清理，清理了 %d", removed)
	}
}

func TestCapacityFloor(t *testing.T) {
	c := New[string, int](0, time.Minute)
	c.Put("a", 1)
	c.Put("b", 2)
	if c.Len() != 1 {
		t.Fatalf("容量 <=0 应按 1 处理，得到 %d", c.Len())
	}
	if _, ok := c.Get("b"); !ok {
		t.Fatal("最后写入的应保留")
	}
}

func TestDeleteAndKeysOrder(t *testing.T) {
	c := New[string, int](4, time.Minute)
	c.Put("a", 1)
	c.Put("b", 2)
	c.Put("c", 3)
	if _, ok := c.Get("a"); !ok {
		t.Fatal("a 应命中")
	}
	keys := c.Keys()
	want := []string{"a", "c", "b"}
	for i := range want {
		if keys[i] != want[i] {
			t.Fatalf("键序 %v，期望 %v", keys, want)
		}
	}
	c.Delete("a")
	if _, ok := c.Get("a"); ok {
		t.Fatal("删除后不应命中")
	}
}

func TestConcurrentAccess(t *testing.T) {
	c := New[int, int](32, time.Minute)
	var wait sync.WaitGroup
	for worker := 0; worker < 8; worker++ {
		wait.Add(1)
		go func(worker int) {
			defer wait.Done()
			for i := 0; i < 200; i++ {
				key := worker*200 + i
				c.Put(key, key)
				c.Get(key)
				if i%7 == 0 {
					c.Delete(key)
				}
			}
		}(worker)
	}
	wait.Wait()
	if c.Len() > 32 {
		t.Fatalf("并发写入后条目数 %d 超过容量", c.Len())
	}
}
