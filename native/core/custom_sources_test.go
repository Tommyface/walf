package core

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestNormalizeCustomConfigMaccms(t *testing.T) {
	cfg := customSourceConfig{
		Name:              "我的短剧站",
		BaseURL:           "https://example.com/",
		Type:              "maccms",
		DetailPathPattern: `^/voddetail/([0-9]+)\.html$`,
	}
	got, err := normalizeCustomConfig(cfg)
	if err != nil {
		t.Fatalf("规范化失败: %v", err)
	}
	if !isCustomSource(got.ID) {
		t.Fatalf("应自动加 custom_ 前缀，实际 %q", got.ID)
	}
	if got.BaseURL != "https://example.com" {
		t.Fatalf("应去掉尾部斜杠，实际 %q", got.BaseURL)
	}
	if got.DetailURLTemplate != "{base}{id}" {
		t.Fatalf("应填默认详情模板，实际 %q", got.DetailURLTemplate)
	}
}

func TestNormalizeCustomConfigRejectsInvalid(t *testing.T) {
	cases := []customSourceConfig{
		{Name: "", BaseURL: "https://a.com", Type: "maccms", DetailPathPattern: `^/d/(\d+)$`},
		{Name: "x", BaseURL: "not-a-url", Type: "maccms", DetailPathPattern: `^/d/(\d+)$`},
		{Name: "x", BaseURL: "https://a.com", Type: "maccms", DetailPathPattern: `^/d/([0-9]+`}, // 坏正则
		{Name: "x", BaseURL: "https://a.com", Type: "aes"},                                     // AES 类型已移除
		{Name: "x", BaseURL: "https://a.com", Type: "unknown"},
	}
	for i, cfg := range cases {
		if _, err := normalizeCustomConfig(cfg); err == nil {
			t.Fatalf("用例 %d 应拒绝无效配置: %+v", i, cfg)
		}
	}
}

func TestCustomRegistryReplaceAndLookup(t *testing.T) {
	r := newCustomRegistry()
	configs := []customSourceConfig{
		{ID: "custom_a", Name: "A站", BaseURL: "https://a.com", Type: "maccms", DetailPathPattern: `^/d/(\d+)$`},
		{ID: "custom_b", Name: "B站", BaseURL: "https://b.com", Type: "maccms", DetailPathPattern: `^/v/(\d+)$`},
	}
	count, rejected := r.replace(configs)
	if len(rejected) != 0 {
		t.Fatalf("不应有被拒绝的配置: %+v", rejected)
	}
	if count != 2 {
		t.Fatalf("应有 2 个源，实际 %d", count)
	}
	a, ok := r.get("custom_a")
	if !ok || a.Name != "A站" {
		t.Fatalf("查不到 custom_a: %+v", a)
	}
	if got := r.sourceForHost("a.com"); got != "custom_a" {
		t.Fatalf("host 反查应为 custom_a，实际 %q", got)
	}
	// 全量替换后旧的应消失。
	if _, rejected := r.replace([]customSourceConfig{
		{ID: "custom_c", Name: "C站", BaseURL: "https://c.com", Type: "maccms", DetailPathPattern: `^/d/(\d+)$`},
	}); len(rejected) != 0 {
		t.Fatalf("不应有被拒绝的配置: %+v", rejected)
	}
	if _, ok := r.get("custom_a"); ok {
		t.Fatal("全量替换后旧源 custom_a 应移除")
	}
}

// 一条无效配置不能让整批注册失败：用户其它能用的自定义源必须照常生效。
func TestCustomRegistryReplaceSkipsInvalidKeepsValid(t *testing.T) {
	r := newCustomRegistry()
	count, rejected := r.replace([]customSourceConfig{
		{ID: "custom_ok", Name: "可用站", BaseURL: "https://ok.com", Type: "maccms", DetailPathPattern: `^/d/(\d+)$`},
		{ID: "custom_legacy", Name: "旧AES站", BaseURL: "https://old.com", Type: "aes"},
	})
	if count != 1 {
		t.Fatalf("应只生效 1 个源，实际 %d", count)
	}
	if len(rejected) != 1 || !strings.Contains(rejected[0], "旧AES站") {
		t.Fatalf("应报告 1 条被拒绝的配置并带站名: %+v", rejected)
	}
	if _, ok := r.get("custom_ok"); !ok {
		t.Fatal("有效源应仍然生效")
	}
	if _, ok := r.get("custom_legacy"); ok {
		t.Fatal("被拒绝的源不应进入注册表")
	}
}

func TestMaccmsProfileFromCustomConfig(t *testing.T) {
	cfg, err := normalizeCustomConfig(customSourceConfig{
		ID:                "custom_test",
		Name:              "测试站",
		BaseURL:           "https://example.com",
		Type:              "maccms",
		DetailPathPattern: `^/voddetail/([0-9]+)\.html$`,
		PlayPathPattern:   `^/vodplay/[0-9]+-[0-9]+-[0-9]+\.html$`,
		DetailURLTemplate: `{base}/voddetail/{id}.html`,
		ListURLTemplate:   `{base}/vodtype/1-{page}.html`,
		SearchURLTemplate: `{base}/search?wd={query}&page={page}`,
	})
	if err != nil {
		t.Fatal(err)
	}
	profile, err := cfg.maccmsProfile()
	if err != nil {
		t.Fatal(err)
	}
	if got := maccmsDetailID("https://example.com/voddetail/123.html", profile); got != "123" {
		t.Fatalf("详情 ID 应为 123，实际 %q", got)
	}
	if got := profile.DetailURL("https://example.com", "456"); got != "https://example.com/voddetail/456.html" {
		t.Fatalf("详情 URL 错误: %q", got)
	}
	if got := profile.ListURL("https://example.com", 3); got != "https://example.com/vodtype/1-3.html" {
		t.Fatalf("目录 URL 错误: %q", got)
	}
	if got := profile.SearchURL("https://example.com", "剧", 2); got != "https://example.com/search?wd=%E5%89%A7&page=2" {
		t.Fatalf("搜索 URL 错误: %q", got)
	}
}

func TestDecodeCustomSourcesBothShapes(t *testing.T) {
	// 裸数组
	arrRaw, _ := json.Marshal([]customSourceConfig{
		{Name: "A", BaseURL: "https://a.com", Type: "maccms", DetailPathPattern: `^/d/(\d+)$`},
	})
	got, err := decodeCustomSources(arrRaw)
	if err != nil || len(got) != 1 {
		t.Fatalf("裸数组解析失败: %v, %+v", err, got)
	}
	// wrapper
	got, err = decodeCustomSources(json.RawMessage(`{"sources":[{"name":"B","baseUrl":"https://b.com","type":"maccms","detailPathPattern":"^/v/([0-9]+)$"}]}`))
	if err != nil || len(got) != 1 || got[0].Name != "B" {
		t.Fatalf("wrapper 解析失败: %v, %+v", err, got)
	}
}

// 旧版本留下的 type=aes 配置必须被明确拒绝，而不是静默变成一个搜不到、
// 不进聚合的空壳源。
func TestNormalizeCustomConfigRejectsLegacyAES(t *testing.T) {
	// 用 JSON 还原旧版配置：aesKey 等字段已从结构体移除，解析时会被忽略，
	// 但 type=aes 仍必须被 normalize 拦下。
	raw := json.RawMessage(`{"sources":[{"name":"旧AES站","baseUrl":"https://a.com","type":"aes","aesKey":"0123456789abcdef"}]}`)
	configs, err := decodeCustomSources(raw)
	if err != nil || len(configs) != 1 {
		t.Fatalf("旧配置应能解析出 1 条: %v, %+v", err, configs)
	}
	if _, err := normalizeCustomConfig(configs[0]); err == nil {
		t.Fatal("type=aes 应被拒绝")
	} else if !strings.Contains(err.Error(), "AES 自定义源已移除") {
		t.Fatalf("错误信息应说明已移除，实际: %v", err)
	}
}

func TestDynamicProfileIntegration(t *testing.T) {
	d := &Downloader{customSources: newCustomRegistry()}
	cfg, err := normalizeCustomConfig(customSourceConfig{
		ID: "custom_x", Name: "X", BaseURL: "https://x.com", Type: "maccms",
		DetailPathPattern: `^/d/(\d+)\.html$`,
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, rejected := d.customSources.replace([]customSourceConfig{cfg}); len(rejected) != 0 {
		t.Fatalf("不应有被拒绝的配置: %+v", rejected)
	}
	profile, found := d.maccmsProfileForDynamic("custom_x")
	if !found || profile.Name != "X" {
		t.Fatalf("动态 profile 查找失败: %+v", profile)
	}
	if !isHuangguoProviderSource("custom_x") {
		t.Fatal("动态源应被白名单认可")
	}
	if _, found := d.maccmsProfileForDynamic("nonexistent"); found {
		t.Fatal("不存在的源不应找到 profile")
	}
}
