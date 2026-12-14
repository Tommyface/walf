package core

import (
	"encoding/json"
	"reflect"
	"strings"
	"testing"
)

func TestAPISlotParsingAndSelection(t *testing.T) {
	var manifest moduleManifest
	raw := []byte(`{"api":[1,2],"apis":[2,3],"adult":false}`)
	if err := json.Unmarshal(raw, &manifest); err != nil {
		t.Fatalf("数组 api 解析失败：%v", err)
	}
	if want := []int{1, 2, 3}; !reflect.DeepEqual(manifest.APIs, want) {
		t.Fatalf("槽位并集不对：got %v, want %v", manifest.APIs, want)
	}
	if selected, err := selectManifestAPISlot(manifest); err != nil || selected != 2 {
		t.Fatalf("择优应为 2，得到 %d / %v", selected, err)
	}

	if selected, err := selectAPISlot([]int{3}); err == nil {
		t.Fatalf("只有 api3 时应拒绝，得到 %d", selected)
	}
	if selected, err := selectAPISlot([]int{0, 2}); err != nil || selected != 2 {
		t.Fatalf("非正数槽位应被忽略后选中 2，得到 %d / %v", selected, err)
	}
	if _, err := selectAPISlot([]int{0}); err == nil {
		t.Fatal("只有非正数槽位应被拒绝")
	}
}

func TestAPISlotNormalizationAndMarshal(t *testing.T) {
	if got := normalizeAPISlots([]int{3, 1, 2}, []int{2, 4, 0}); !reflect.DeepEqual(got, []int{1, 2, 3, 4}) {
		t.Fatalf("归一化不对：%v", got)
	}
	raw, err := json.Marshal(moduleManifest{API: 2, APIs: []int{1, 2, 3}})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"api":2`) {
		t.Fatalf("序列化应写回生效槽位，得到 %s", raw)
	}
}

func TestParseModuleSelectsHighestSupportedAPISlot(t *testing.T) {
	manifest := map[string]any{
		"id": "api-slots", "name": "槽位探测", "version": "1.0.0",
		"runtime": moduleRuntimeJS, "api": []int{1, 2, 3},
		"minApi": 2, "adult": false,
	}
	raw, err := json.Marshal(manifest)
	if err != nil {
		t.Fatal(err)
	}
	module, err := parseModule(raw, []byte(api2ModuleCode), "")
	if err != nil {
		t.Fatalf("包含未来槽位的模块应被接受：%v", err)
	}
	if module.manifest.API != 2 {
		t.Fatalf("当前应用应选槽位 2，得到 %d", module.manifest.API)
	}

	manifest["minApi"] = 3
	raw, _ = json.Marshal(manifest)
	if _, err := parseModule(raw, []byte(api2ModuleCode), ""); err == nil {
		t.Fatal("minApi=3 应拒绝（当前选中槽位 2）")
	}
}

func TestModuleRegistryEntryAPISlots(t *testing.T) {
	raw := []byte(`{"name":"test","api":2,"plugins":[{"id":"x","name":"X","adult":false,` +
		`"mainSha256":"` + strings.Repeat("a", 64) + `","zip":"https://example.com/x.zip",` +
		`"apis":[1,2,3]}]}`)
	list, err := ParseModuleRegistry(raw)
	if err != nil {
		t.Fatalf("多槽位清单应被接受：%v", err)
	}
	slots := moduleRegistryEntryAPIs(list.Entries[0])
	if want := []int{1, 2, 3}; !reflect.DeepEqual(slots, want) {
		t.Fatalf("清单条目槽位不对：got %v, want %v", slots, want)
	}
	if selected, err := selectAPISlot(slots); err != nil || selected != 2 {
		t.Fatalf("清单条目应选中 2，得到 %d / %v", selected, err)
	}
}
