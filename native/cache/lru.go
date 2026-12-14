// Package cache 提供带 TTL 的 LRU 容器。
//
// 聚合链路有三层缓存（内存 / 磁盘分源 / CDN），三层的淘汰策略必须一致，
// 否则同一份数据在内存里被随机挤掉、在磁盘上却还在，排查时看不出到底命中哪层。
// 这里只做最基础的那一层：有容量上限、按最近使用淘汰、过期即失效。
package cache

import (
	"container/list"
	"sync"
	"time"
)

type item[K comparable, V any] struct {
	key     K
	value   V
	expires time.Time
}

// Cache 是并发安全的 LRU + TTL 容器。
type Cache[K comparable, V any] struct {
	mu       sync.Mutex
	capacity int
	ttl      time.Duration
	now      func() time.Time
	order    *list.List
	items    map[K]*list.Element
}

// New 创建缓存。capacity <= 0 视为 1；ttl <= 0 表示永不过期。
func New[K comparable, V any](capacity int, ttl time.Duration) *Cache[K, V] {
	if capacity <= 0 {
		capacity = 1
	}
	return &Cache[K, V]{
		capacity: capacity,
		ttl:      ttl,
		now:      time.Now,
		order:    list.New(),
		items:    make(map[K]*list.Element, capacity),
	}
}

// Get 取值并把该键移到最近使用位置。
func (c *Cache[K, V]) Get(key K) (V, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	element, ok := c.items[key]
	if !ok {
		var zero V
		return zero, false
	}
	entry := element.Value.(*item[K, V])
	if c.expired(entry) {
		c.removeElement(element)
		var zero V
		return zero, false
	}
	c.order.MoveToFront(element)
	return entry.value, true
}

// Put 写入并淘汰最久未使用的项。
func (c *Cache[K, V]) Put(key K, value V) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if element, ok := c.items[key]; ok {
		entry := element.Value.(*item[K, V])
		entry.value = value
		entry.expires = c.deadline()
		c.order.MoveToFront(element)
		return
	}
	entry := &item[K, V]{key: key, value: value, expires: c.deadline()}
	c.items[key] = c.order.PushFront(entry)
	for len(c.items) > c.capacity {
		if tail := c.order.Back(); tail != nil {
			c.removeElement(tail)
		} else {
			break
		}
	}
}

// Delete 删除单个键。
func (c *Cache[K, V]) Delete(key K) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if element, ok := c.items[key]; ok {
		c.removeElement(element)
	}
}

// Len 返回当前条目数（含尚未被淘汰的过期项）。
func (c *Cache[K, V]) Len() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return len(c.items)
}

// PurgeExpired 清掉全部过期项，返回清理数量。
func (c *Cache[K, V]) PurgeExpired() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	removed := 0
	for element := c.order.Back(); element != nil; {
		previous := element.Prev()
		if c.expired(element.Value.(*item[K, V])) {
			c.removeElement(element)
			removed++
		}
		element = previous
	}
	return removed
}

// Keys 按最近使用到最久未使用返回键序，供自检与诊断使用。
func (c *Cache[K, V]) Keys() []K {
	c.mu.Lock()
	defer c.mu.Unlock()
	keys := make([]K, 0, len(c.items))
	for element := c.order.Front(); element != nil; element = element.Next() {
		keys = append(keys, element.Value.(*item[K, V]).key)
	}
	return keys
}

func (c *Cache[K, V]) deadline() time.Time {
	if c.ttl <= 0 {
		return time.Time{}
	}
	return c.now().Add(c.ttl)
}

func (c *Cache[K, V]) expired(entry *item[K, V]) bool {
	if entry.expires.IsZero() {
		return false
	}
	return c.now().After(entry.expires)
}

func (c *Cache[K, V]) removeElement(element *list.Element) {
	c.order.Remove(element)
	delete(c.items, element.Value.(*item[K, V]).key)
}
