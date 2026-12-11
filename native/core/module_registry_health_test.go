package core

import (
	"encoding/json"
	"strings"
	"testing"
)

func registryWithHealth(health any) []byte {
	entry := map[string]any{
		"id":         "hongguo",
		"name":       "红果短剧",
		"version":    "1.0.0",
		"adult":      false,
		"mainSha256": strings.Repeat("a", 64),
		"zip":        "https://example.invalid/hongguo-1.0.0.zip",
	}
	if health != nil {
		entry["health"] = health
	}
	raw, _ := json.Marshal(map[string]any{"api": 2, "plugins": []any{entry}})
	return raw
}

func healthBlock(rate any, latency any, days int, verdict string) map[string]any {
	return map[string]any{
		"successRate":  rate,
		"avgLatencyMs": latency,
		"checkedAt":    "2026-12-11T00:00:00Z",
		"failureDays":  days,
		"verdict":      verdict,
	}
}

func TestRegistryHealthParsesAndValidates(t *testing.T) {
	cases := []struct {
		name    string
		health  map[string]any
		want    string
		retire  bool
		wantErr string
	}{
		{"健康", healthBlock(0.97, int64(820), 0, "healthy"), "healthy", false, ""},
		{"降级", healthBlock(0.41, int64(2400), 2, "degraded"), "degraded", false, ""},
		{"建议下架", healthBlock(0.12, nil, 9, "retired_suggested"), "retired_suggested", true, ""},
		{"没观测", healthBlock(nil, nil, 0, "unknown"), "unknown", false, ""},
		{"结论与数字不符", healthBlock(0.97, nil, 0, "degraded"), "", false, "不符"},
		{"成功率越界", healthBlock(1.7, nil, 0, "healthy"), "", false, "0~1"},
		{"失败天数为负", healthBlock(0.5, nil, -3, "degraded"), "", false, "failureDays"},
		{"结论非法", healthBlock(0.9, nil, 0, "great"), "", false, "verdict"},
	}
	for _, item := range cases {
		t.Run(item.name, func(t *testing.T) {
			list, err := ParseModuleRegistry(registryWithHealth(item.health))
			if item.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), item.wantErr) {
					t.Fatalf("期望错误包含 %q，得到 %v", item.wantErr, err)
				}
				return
			}
			if err != nil {
				t.Fatalf("不该失败：%v", err)
			}
			entry := list.Entries[0]
			if got := entry.ExpectedVerdict(); got != item.want {
				t.Fatalf("verdict = %q，期望 %q", got, item.want)
			}
			if entry.SuggestsRetire() != item.retire {
				t.Fatalf("SuggestsRetire = %v，期望 %v", entry.SuggestsRetire(), item.retire)
			}
		})
	}
}

func TestRegistryHealthOptional(t *testing.T) {
	list, err := ParseModuleRegistry(registryWithHealth(nil))
	if err != nil {
		t.Fatalf("缺 health 不该失败：%v", err)
	}
	if list.Entries[0].Health != nil {
		t.Fatalf("缺 health 时应为 nil")
	}
	if got := list.Entries[0].ExpectedVerdict(); got != "unknown" {
		t.Fatalf("缺 health 的结论应为 unknown，得到 %q", got)
	}
}

func TestRegistryHealthOnlySuggestsWithoutHiding(t *testing.T) {
	list, err := ParseModuleRegistry(registryWithHealth(healthBlock(0.05, nil, 12, "retired_suggested")))
	if err != nil {
		t.Fatalf("不该失败：%v", err)
	}
	entry := list.Entries[0]
	if !entry.SuggestsRetire() {
		t.Fatalf("应给出下架建议")
	}
	if !entry.CanInstall() {
		t.Fatalf("建议下架不等于禁止安装：ConInstall 应为 true")
	}
	if len(list.EntriesFiltered(false)) != 1 {
		t.Fatalf("建议下架的条目仍应出现在清单里，由界面提示")
	}
}
