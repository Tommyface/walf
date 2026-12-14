package core

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
)

// API 槽位择优。
//
// 旧 manifest 只写 `api: 2`。新 manifest 可以写 `api: [1, 2]`，也可以保留
// `api: 2` 再用 `apis: [1, 2]` 追加槽位，两者取并集。宿主在当前应用支持的
// 版本范围内选最高的一个写进 moduleManifest.API；这样 api3 上线前，同一个
// 模块包可以先声明 [2, 3]，老 App 跑 2、新 App 跑 3，不需要发两次包。
//
// 声明槽位高于当前上限不是错误——那是给未来 App 准备的；只有「一个可用槽位
// 都没有」才拒绝加载。

// decodeAPIDecl 接受 api 字段的整数或数组写法。
func decodeAPIDecl(raw json.RawMessage) ([]int, error) {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || bytes.Equal(trimmed, []byte("null")) {
		return nil, nil
	}
	if trimmed[0] == '[' {
		var slots []int
		if err := json.Unmarshal(trimmed, &slots); err != nil {
			return nil, fmt.Errorf("api 必须是整数或整数数组：%w", err)
		}
		return slots, nil
	}
	var single int
	if err := json.Unmarshal(trimmed, &single); err != nil {
		return nil, fmt.Errorf("api 必须是整数或整数数组：%w", err)
	}
	return []int{single}, nil
}

// normalizeAPISlots 合并多组声明，去重、排序，并拒绝非正数槽位。
func normalizeAPISlots(groups ...[]int) []int {
	seen := make(map[int]bool)
	var slots []int
	for _, group := range groups {
		for _, slot := range group {
			if slot <= 0 || seen[slot] {
				continue
			}
			seen[slot] = true
			slots = append(slots, slot)
		}
	}
	sort.Ints(slots)
	return slots
}

// UnmarshalJSON 让 api 字段同时兼容单值与数组写法。
func (manifest *moduleManifest) UnmarshalJSON(data []byte) error {
	type alias moduleManifest
	aux := struct {
		alias
		API json.RawMessage `json:"api"`
	}{}
	if err := json.Unmarshal(data, &aux); err != nil {
		return err
	}
	*manifest = moduleManifest(aux.alias)
	declared, err := decodeAPIDecl(aux.API)
	if err != nil {
		return err
	}
	manifest.APIs = normalizeAPISlots(declared, manifest.APIs)
	return nil
}

// MarshalJSON 把择优后的生效槽位写回 api 字段，保持旧工具链可读。
func (manifest moduleManifest) MarshalJSON() ([]byte, error) {
	type alias moduleManifest
	effective := manifest.API
	if effective == 0 && len(manifest.APIs) > 0 {
		selected, err := selectAPISlot(manifest.APIs)
		if err != nil {
			return nil, err
		}
		effective = selected
	}
	out := struct {
		alias
		API int `json:"api"`
	}{alias: alias(manifest), API: effective}
	return json.Marshal(out)
}

// moduleDeclaredAPIs 返回清单上所有声明槽位（含择优后的单值）。
func moduleDeclaredAPIs(manifest moduleManifest) []int {
	return normalizeAPISlots(manifest.APIs, []int{manifest.API})
}

// moduleRegistryEntryAPIs 返回清单条目的声明槽位。老条目只有 api 单值。
func moduleRegistryEntryAPIs(entry moduleRegistryEntry) []int {
	return normalizeAPISlots(entry.APIs, []int{entry.API})
}

// selectAPISlot 在当前应用支持的范围内选最高槽位。
//
// 高于上限的槽位会被跳过而不是报错：这正是多槽位共存的目的。
func selectAPISlot(slots []int) (int, error) {
	normalized := normalizeAPISlots(slots)
	if len(normalized) == 0 {
		return 0, errors.New("模块接口版本缺少有效的 api 槽位声明")
	}
	for index := len(normalized) - 1; index >= 0; index-- {
		slot := normalized[index]
		if slot >= moduleAPIVersionMin && slot <= moduleAPIVersion {
			return slot, nil
		}
	}
	return 0, fmt.Errorf("模块接口版本为 %d，当前应用支持 %d~%d",
		normalized[len(normalized)-1], moduleAPIVersionMin, moduleAPIVersion)
}

// selectManifestAPISlot 按 manifest 声明选槽位。
func selectManifestAPISlot(manifest moduleManifest) (int, error) {
	return selectAPISlot(moduleDeclaredAPIs(manifest))
}
