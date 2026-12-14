package core

import (
	"bytes"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// 双引擎对拍：同一批固定输入，在 goja 与 moejs 两个构建下各跑一遍，
// 归一化后的 JSON 必须与黄金文件 testdata/engine_parity.json 逐字相等。
//
// 黄金文件由 goja 构建生成（-update-parity）；moejs 构建只读不写——
// 两边都能改写的文件等于没有约束。任一引擎下测试失败都说明行为漂移。
var parityUpdate = flag.Bool("update-parity", false, "用当前引擎的输出重写 testdata/engine_parity.json")

const parityGoldenPath = "testdata/engine_parity.json"

// parityFixtureDir 是 hongguo 的抓包夹具目录（相对 native/core）。
const parityFixtureDir = "../../test/modules/hongguo/fixtures"

// parityHost 按 URL 返回固定夹具，不发真实网络请求。
//
// 映射与 test/modules/hongguo/parse.test.mjs 保持一致：
// 首页 → home.html，榜单 → rank.html，详情 → detail.html，其余 404。
type parityHost struct {
	home, rank, detail []byte
}

func (h parityHost) Do(request *http.Request, _ time.Duration) (*http.Response, error) {
	status := http.StatusOK
	var body []byte
	switch {
	case request.URL.String() == "https://hongguoduanju.com/":
		body = h.home
	case strings.Contains(request.URL.String(), "/rank/"):
		body = h.rank
	case strings.Contains(request.URL.String(), "/detail?series_id="):
		body = h.detail
	default:
		status = http.StatusNotFound
	}
	return &http.Response{
		StatusCode: status,
		Header:     http.Header{"Content-Type": []string{"text/html; charset=utf-8"}},
		Body:       io.NopCloser(bytes.NewReader(body)),
	}, nil
}

// parityCase 是一次导出调用。Inputs 会按 JSON 原样传给模块。
type parityCase struct {
	Name     string `json:"name"`
	Module   string `json:"module"`
	Function string `json:"function"`
	Inputs   []any  `json:"inputs"`
}

// parityResult 是一次调用的归一化结果：成功给 Result，失败给 Error。
type parityResult struct {
	Name   string `json:"name"`
	Module string `json:"module"`
	Action string `json:"action"`
	Inputs []any  `json:"inputs"`
	Result any    `json:"result,omitempty"`
	Error  string `json:"error,omitempty"`
}

func parityCases() []parityCase {
	hongguoTask := map[string]any{
		"source":   "hongguo",
		"sourceId": "7716780478744759358",
		"chapter": map[string]any{
			"id":       "hongguo:7716780478744759358:v1_test",
			"sourceId": "7716780478744759358",
			"videoId":  "v1_test",
			"videoUrl": "v1_test",
		},
	}
	return []parityCase{
		{Name: "jsexample/categories", Module: "jsexample", Function: "categories", Inputs: []any{}},
		{Name: "jsexample/catalogPage/empty", Module: "jsexample", Function: "catalogPage", Inputs: []any{1, ""}},
		{Name: "jsexample/catalogPage/romance", Module: "jsexample", Function: "catalogPage", Inputs: []any{2, "romance"}},
		{Name: "jsexample/catalogPage/invalid", Module: "jsexample", Function: "catalogPage", Inputs: []any{1, "no-such"}},
		{Name: "jsexample/search", Module: "jsexample", Function: "search", Inputs: []any{1, "示例"}},
		{Name: "jsexample/detail", Module: "jsexample", Function: "detail", Inputs: []any{"jsexample:1"}},
		{Name: "jsexample/resolveMedia", Module: "jsexample", Function: "resolveMedia", Inputs: []any{map[string]any{
			"source": "jsexample", "sourceId": "1",
			"chapter": map[string]any{"id": "jsexample:1:1", "sourceId": "1", "currentEpisode": 1},
		}}},
		{Name: "hongguo/categories", Module: "hongguo", Function: "categories", Inputs: []any{}},
		{Name: "hongguo/catalogPage/home", Module: "hongguo", Function: "catalogPage", Inputs: []any{1, ""}},
		{Name: "hongguo/catalogPage/rank", Module: "hongguo", Function: "catalogPage", Inputs: []any{1, "hot-drama"}},
		{Name: "hongguo/catalogPage/rank2", Module: "hongguo", Function: "catalogPage", Inputs: []any{2, "hot-drama"}},
		{Name: "hongguo/search", Module: "hongguo", Function: "search", Inputs: []any{1, "剧"}},
		{Name: "hongguo/detail", Module: "hongguo", Function: "detail", Inputs: []any{"hongguo:7716780478744759358"}},
		{Name: "hongguo/resolveMedia", Module: "hongguo", Function: "resolveMedia", Inputs: []any{hongguoTask}},
	}
}

// parityProviders 加载两个真实模块（随包 hongguo + 示例 jsexample）。
// hongguo 的产物走 host.fetch，挂上夹具宿主；jsexample 不访问网络。
func parityProviders(t *testing.T) map[string]*jsProvider {
	t.Helper()
	home, err := os.ReadFile(filepath.Join(parityFixtureDir, "home.html"))
	if err != nil {
		t.Fatalf("读取夹具失败：%v", err)
	}
	rank, err := os.ReadFile(filepath.Join(parityFixtureDir, "rank.html"))
	if err != nil {
		t.Fatalf("读取夹具失败：%v", err)
	}
	detail, err := os.ReadFile(filepath.Join(parityFixtureDir, "detail.html"))
	if err != nil {
		t.Fatalf("读取夹具失败：%v", err)
	}
	host := parityHost{home: home, rank: rank, detail: detail}
	dirs := map[string]string{
		"jsexample": "../module_example/jsexample",
		"hongguo":   "../../modules/hongguo",
	}
	out := make(map[string]*jsProvider, len(dirs))
	for id, dir := range dirs {
		raw, err := os.ReadFile(filepath.Join(dir, moduleManifestFile))
		if err != nil {
			t.Fatalf("读取 %s 清单失败：%v", id, err)
		}
		code, err := os.ReadFile(filepath.Join(dir, moduleEntryFile))
		if err != nil {
			t.Fatalf("读取 %s 入口失败：%v", id, err)
		}
		module, err := parseModule(raw, code, dir)
		if err != nil {
			t.Fatalf("加载模块 %s 失败：%v", id, err)
		}
		module.active.host = host
		out[id] = module.active
	}
	return out
}

// TestEngineParity 固定输入跑两个模块，结果与黄金文件逐字比对。
func TestEngineParity(t *testing.T) {
	providers := parityProviders(t)
	results := make([]parityResult, 0, len(parityCases()))
	for _, item := range parityCases() {
		provider := providers[item.Module]
		if provider == nil {
			t.Fatalf("缺少模块 %s 的 provider", item.Module)
		}
		// 每个用例从空缓存开始：两边调用序列一致，缓存命中自然一致。
		DropModuleFetchCache()
		var result any
		err := provider.call(context.Background(), item.Function, &result, item.Inputs...)
		entry := parityResult{
			Name: item.Name, Module: item.Module, Action: item.Function, Inputs: item.Inputs,
		}
		if err != nil {
			entry.Error = normalizeParityError(err)
		} else {
			entry.Result = result
		}
		results = append(results, entry)
	}
	encoded, err := json.MarshalIndent(results, "", "  ")
	if err != nil {
		t.Fatalf("序列化对拍结果失败：%v", err)
	}
	encoded = append(encoded, '\n')

	if *parityUpdate {
		if err := os.MkdirAll(filepath.Dir(parityGoldenPath), 0o755); err != nil {
			t.Fatalf("创建 testdata 失败：%v", err)
		}
		if err := os.WriteFile(parityGoldenPath, encoded, 0o644); err != nil {
			t.Fatalf("写入黄金文件失败：%v", err)
		}
		t.Logf("已重写黄金文件：%s（%d 个用例）", parityGoldenPath, len(results))
		return
	}
	want, err := os.ReadFile(parityGoldenPath)
	if err != nil {
		t.Fatalf("读取黄金文件失败（先跑 go test ./core/ -run TestEngineParity -update-parity）：%v", err)
	}
	if !bytes.Equal(encoded, want) {
		t.Fatalf("对拍结果与黄金文件不一致\n%s", parityDiff(want, encoded))
	}
	t.Logf("对拍一致：%d 个用例", len(results))
}

// normalizeParityError 只保留错误消息的第一行。
//
// 两个引擎的堆栈格式不同（goja 带 at 行号，moejs 的栈形制另一样），
// 对拍要守的是「是否报错 + 报的什么错」，不是栈怎么排版。
func normalizeParityError(err error) string {
	text := strings.TrimSpace(err.Error())
	if index := strings.IndexByte(text, '\n'); index >= 0 {
		text = text[:index]
	}
	return strings.TrimSpace(text)
}

// parityDiff 给出首个差异位置附近的上下文，避免几百行 JSON 全量刷屏。
func parityDiff(want, got []byte) string {
	wantLines := strings.Split(string(want), "\n")
	gotLines := strings.Split(string(got), "\n")
	limit := len(wantLines)
	if len(gotLines) < limit {
		limit = len(gotLines)
	}
	first := -1
	for index := 0; index < limit; index++ {
		if wantLines[index] != gotLines[index] {
			first = index
			break
		}
	}
	if first < 0 {
		first = limit
	}
	start := first - 6
	if start < 0 {
		start = 0
	}
	end := first + 10
	var builder strings.Builder
	fmt.Fprintf(&builder, "首个差异在第 %d 行（黄金 %d 行，实际 %d 行）\n", first+1, len(wantLines), len(gotLines))
	for index := start; index < end && index < len(wantLines); index++ {
		fmt.Fprintf(&builder, "  - %s\n", wantLines[index])
	}
	for index := start; index < end && index < len(gotLines); index++ {
		fmt.Fprintf(&builder, "  + %s\n", gotLines[index])
	}
	return builder.String()
}
