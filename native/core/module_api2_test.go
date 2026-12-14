package core

import (
	"context"
	"encoding/json"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/dop251/goja"
)

// api 2 的验收分两半：清单能接受这个版本号，以及「一个卡住的模块不拖累另一个」。
// 前者靠 parseModule，后者靠两个 provider 并发调用。

func apiManifest(t *testing.T, api int) []byte {
	t.Helper()
	manifest := moduleManifest{
		ID: "api-probe", Name: "接口探测", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: api, Adult: boolPtr(false),
	}
	raw, err := json.Marshal(manifest)
	if err != nil {
		t.Fatalf("序列化清单失败：%v", err)
	}
	return raw
}

const api2ModuleCode = `
module.exports = {
	async categories() { return [{ id: "", name: "全部" }]; },
	async catalogPage(args) {
		const page = await Promise.resolve(args.page || 1);
		return { items: [{ id: "a" + page, title: "异步短剧" }], hasMore: false };
	},
	async search(args) { return { items: [], hasMore: false }; },
	async detail(args) { return { id: args.id, title: "异步短剧" }; },
	async resolveMedia(args) { return { url: "https://example.invalid/ep.m3u8" }; }
};
`

func TestParseModuleAcceptsAPI2(t *testing.T) {
	module, err := parseModule(apiManifest(t, 2), []byte(api2ModuleCode), "")
	if err != nil {
		t.Fatalf("api 2 清单应被接受：%v", err)
	}
	if module.manifest.API != 2 {
		t.Fatalf("清单 api 应记为 2，得到 %d", module.manifest.API)
	}
	var result struct {
		Items []struct {
			ID    string `json:"id"`
			Title string `json:"title"`
		} `json:"items"`
	}
	if err := module.active.call(context.Background(), "catalogPage", &result, map[string]any{"page": 2}); err != nil {
		t.Fatalf("异步导出调用失败：%v", err)
	}
	if len(result.Items) != 1 || result.Items[0].ID != "a2" {
		t.Fatalf("异步导出结果不符：%+v", result)
	}
}

func TestParseModuleStillAcceptsAPI1(t *testing.T) {
	code := []byte(`
module.exports = {
	categories: function() { return [{ id: "", name: "全部" }]; },
	catalogPage: function(args) { return { items: [{ id: "s1", title: "同步短剧" }], hasMore: false }; },
	search: function() { return { items: [], hasMore: false }; },
	detail: function(args) { return { id: args.id, title: "同步短剧" }; },
	resolveMedia: function() { return { url: "https://example.invalid/ep.m3u8" }; }
};
`)
	if _, err := parseModule(apiManifest(t, 1), code, ""); err != nil {
		t.Fatalf("api 1 清单应继续被接受：%v", err)
	}
}

func TestParseModuleRejectsAPIVersionOutOfRange(t *testing.T) {
	for _, api := range []int{0, 3, 99} {
		_, err := parseModule(apiManifest(t, api), []byte(api2ModuleCode), "")
		if err == nil {
			t.Fatalf("api %d 应被拒绝", api)
		}
		if !strings.Contains(err.Error(), "接口版本") {
			t.Fatalf("api %d 的报错应说明接口版本，得到 %v", api, err)
		}
	}
}

func TestParseModuleRejectsMissingAsyncExports(t *testing.T) {
	code := []byte(`module.exports = { async catalogPage() { return { items: [], hasMore: false }; } };`)
	_, err := parseModule(apiManifest(t, 2), code, "")
	if err == nil || !strings.Contains(err.Error(), "缺少必需导出") {
		t.Fatalf("残缺模块应被契约闸拦下，得到 %v", err)
	}
}

// 一个永不 resolve 的模块必须在自己的超时里结束，且不影响另一个模块的调用。
func TestHungModuleDoesNotBlockOtherModule(t *testing.T) {
	hung := &jsModule{manifest: moduleManifest{ID: "hung"}, program: mustCompileModule(t, "hung", `
module.exports = { catalogPage: function() { return new Promise(function() {}); } };
`)}
	hungProvider := newJSProvider(hung)
	fast := &jsModule{manifest: moduleManifest{ID: "fast"}, program: mustCompileModule(t, "fast", `
module.exports = { catalogPage: async function() { return { items: [], hasMore: false }; } };
`)}
	fastProvider := newJSProvider(fast)

	var wg sync.WaitGroup
	wg.Add(2)
	start := time.Now()
	var fastElapsed time.Duration
	var fastErr, hungErr error
	go func() {
		defer wg.Done()
		ctx, cancel := context.WithTimeout(context.Background(), 300*time.Millisecond)
		defer cancel()
		var out any
		hungErr = hungProvider.call(ctx, "catalogPage", &out, map[string]any{"page": 1})
	}()
	go func() {
		defer wg.Done()
		var out any
		fastErr = fastProvider.call(context.Background(), "catalogPage", &out, map[string]any{"page": 1})
		fastElapsed = time.Since(start)
	}()
	wg.Wait()

	if fastErr != nil {
		t.Fatalf("正常模块不该受影响：%v", fastErr)
	}
	if fastElapsed > 200*time.Millisecond {
		t.Fatalf("正常模块被卡住，耗时 %s", fastElapsed)
	}
	if hungErr == nil {
		t.Fatal("卡住的模块应以超时结束")
	}
}

func mustCompileModule(t *testing.T, id, code string) *goja.Program {
	t.Helper()
	wrapped := "(function(module, exports, host){\n" + code + "\n})"
	program, err := goja.Compile(id, wrapped, false)
	if err != nil {
		t.Fatalf("编译 %s 失败：%v", id, err)
	}
	return program
}
