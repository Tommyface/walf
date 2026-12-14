package core

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// 这一组测试覆盖 module_host_ext.go 的七项新能力。
//
// 原则：宿主方法直接调（不与 JS 纠缠），凡是「必须在 JS 里才有意义」的
// （catalogContext / isKnown / reportProgress）就走真实模块，避免测成
// 「把 Go 函数再包一层」。

func hostExtManifest() moduleManifest {
	return moduleManifest{
		ID: "host-ext", Name: "能力测试", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false),
	}
}

// runCatalogPage 跑一次真实模块调用，返回第一张卡片的标题。
//
// 用标题当「信道」：jsDramaPage 只解析固定字段，模块把想断言的东西
// 塞进 title 最省事，也不用为测试给线上结构加调试字段。
func runCatalogPage(t *testing.T, provider *jsProvider, page int, category string) string {
	t.Helper()
	items, _, err := provider.CatalogPage(context.Background(), page, category)
	if err != nil {
		t.Fatalf("catalogPage 调用失败：%v", err)
	}
	if len(items) == 0 {
		t.Fatal("模块应返回至少一条")
	}
	return items[0].Title
}

func TestModuleInvocationForReadsArguments(t *testing.T) {
	cases := []struct {
		name string
		args []any
		want moduleInvocation
	}{
		{
			name: "目录页",
			args: []any{2, "动作"},
			want: moduleInvocation{Action: "catalogPage", Page: 2, Category: "动作"},
		},
		{
			name: "搜索",
			args: []any{1, "关键词"},
			want: moduleInvocation{Action: "search", Page: 1, Query: "关键词"},
		},
		{
			name: "详情",
			args: []any{"drama-7"},
			want: moduleInvocation{Action: "detail", SourceID: "drama-7"},
		},
		{
			name: "取流",
			args: []any{Task{DramaID: "drama-9"}},
			want: moduleInvocation{Action: "resolveMedia", SourceID: "drama-9"},
		},
		{
			name: "无参分类",
			args: nil,
			want: moduleInvocation{Action: "categories"},
		},
	}
	for _, testCase := range cases {
		t.Run(testCase.name, func(t *testing.T) {
			got := moduleInvocationFor(testCase.want.Action, testCase.args)
			if got != testCase.want {
				t.Fatalf("上下文不对，want %+v，got %+v", testCase.want, got)
			}
		})
	}
}

func TestCatalogContextReportsInvocation(t *testing.T) {
	provider, err := newTestJSProvider(hostExtManifest(), []byte(`
module.exports.catalogPage = function(page, category) {
  return {
    items: [{id: "ep-" + page, title: JSON.stringify(host.catalogContext()), source: "host-ext"}],
    hasMore: false
  };
};`))
	if err != nil {
		t.Fatal(err)
	}
	title := runCatalogPage(t, provider, 3, "动作")

	var got jsCatalogContext
	if err := json.Unmarshal([]byte(title), &got); err != nil {
		t.Fatalf("标题不是合法上下文 JSON：%v（%s）", err, title)
	}
	if got.Action != "catalogPage" || got.Page != 3 || got.Category != "动作" {
		t.Fatalf("上下文不对：%+v", got)
	}
	// 非聚合调用不应带 groupId，否则前端的轮次过滤会误判。
	if got.Aggregate || got.GroupID != "" {
		t.Fatalf("非聚合调用不该带轮次：%+v", got)
	}
}

func TestCatalogContextCarriesAggregateGroup(t *testing.T) {
	provider, err := newTestJSProvider(hostExtManifest(), []byte(`
module.exports.catalogPage = function(page, category) {
  return {
    items: [{id: "ep-" + page, title: JSON.stringify(host.catalogContext()), source: "host-ext"}],
    hasMore: false
  };
};`))
	if err != nil {
		t.Fatal(err)
	}
	ctx := withAggregateGroup(context.Background(), "agg-42")
	items, _, err := provider.CatalogPage(ctx, 1, "")
	if err != nil {
		t.Fatal(err)
	}
	var got jsCatalogContext
	if err := json.Unmarshal([]byte(items[0].Title), &got); err != nil {
		t.Fatal(err)
	}
	if !got.Aggregate || got.GroupID != "agg-42" {
		t.Fatalf("聚合轮次应透传到模块，got %+v", got)
	}
}

func TestIsKnownSeesPreviousPages(t *testing.T) {
	provider, err := newTestJSProvider(hostExtManifest(), []byte(`
module.exports.catalogPage = function(page, category) {
  return {
    items: [{id: "ep-" + page, title: host.isKnown("ep-1") ? "known" : "new", source: "host-ext"}],
    hasMore: true
  };
};`))
	if err != nil {
		t.Fatal(err)
	}
	// 第一页时本轮还没登记任何 id：模块问 ep-1 应得到 new。
	if got := runCatalogPage(t, provider, 1, ""); got != "new" {
		t.Fatalf("第一页时 ep-1 不该是已知，got %s", got)
	}
	// 第一页返回后宿主登记了 ep-1，第二页应能查到。
	if got := runCatalogPage(t, provider, 2, ""); got != "known" {
		t.Fatalf("第二页时 ep-1 应已知，got %s", got)
	}
}

func TestIsKnownResetsOnFirstPage(t *testing.T) {
	provider, err := newTestJSProvider(hostExtManifest(), []byte(`
module.exports.catalogPage = function(page, category) {
  return {
    items: [{id: "ep-" + page, title: host.isKnown("ep-1") ? "known" : "new", source: "host-ext"}],
    hasMore: true
  };
};`))
	if err != nil {
		t.Fatal(err)
	}
	_ = runCatalogPage(t, provider, 1, "")
	_ = runCatalogPage(t, provider, 2, "")
	// 用户切回第一页就是新的一轮：上一轮的 ep-1 不能残留。
	if got := runCatalogPage(t, provider, 1, ""); got != "new" {
		t.Fatalf("回到第一页应清空本轮登记，got %s", got)
	}
}

func TestReportProgressEmitsThrottledEvent(t *testing.T) {
	resetNativeEvents()
	t.Cleanup(resetNativeEvents)
	provider, err := newTestJSProvider(hostExtManifest(), []byte(`
module.exports.catalogPage = function(page, category) {
  host.reportProgress(1, 3, "解析中");
  host.reportProgress(2, 3, "解析中");
  return {items: [{id: "ep-1", title: "ok", source: "host-ext"}], hasMore: false};
};`))
	if err != nil {
		t.Fatal(err)
	}
	ctx := withAggregateGroup(context.Background(), "agg-7")
	if _, _, err := provider.CatalogPage(ctx, 1, ""); err != nil {
		t.Fatal(err)
	}

	progress := []nativeEvent{}
	for _, event := range drainEvents(t) {
		if event.Kind == eventKindProgress {
			progress = append(progress, event)
		}
	}
	// 两条上报只应留下一条：100ms 内第二条被压掉了，否则一页 30 条会把
	// 事件队列里真正重要的「某源返回了」挤出去。
	if len(progress) != 1 {
		t.Fatalf("应只保留 1 条进度事件，got %d", len(progress))
	}
	event := progress[0]
	if event.Source != "host-ext" || event.GroupID != "agg-7" {
		t.Fatalf("进度事件应带模块 id 与本轮 groupId，got %+v", event)
	}
	if event.Done != 1 || event.Total != 3 || event.Message != "解析中" {
		t.Fatalf("进度数值不对：%+v", event)
	}
}

func TestReportProgressRejectsNegative(t *testing.T) {
	provider, err := newTestJSProvider(hostExtManifest(), []byte(`
module.exports.catalogPage = function(page, category) {
  var title = "accepted";
  try { host.reportProgress(-1, 3, ""); } catch (error) { title = "rejected"; }
  return {items: [{id: "ep-1", title: title, source: "host-ext"}], hasMore: false};
};`))
	if err != nil {
		t.Fatal(err)
	}
	if got := runCatalogPage(t, provider, 1, ""); got != "rejected" {
		t.Fatalf("负数进度应抛错，got %s", got)
	}
}

func TestReportProgressClampsToTotal(t *testing.T) {
	resetNativeEvents()
	t.Cleanup(resetNativeEvents)
	provider, err := newTestJSProvider(hostExtManifest(), []byte(`
module.exports.catalogPage = function(page, category) {
  host.reportProgress(9, 3, "");
  return {items: [{id: "ep-1", title: "ok", source: "host-ext"}], hasMore: false};
};`))
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := provider.CatalogPage(context.Background(), 1, ""); err != nil {
		t.Fatal(err)
	}
	for _, event := range drainEvents(t) {
		if event.Kind != eventKindProgress {
			continue
		}
		if event.Done != 3 {
			t.Fatalf("超出总数的进度应夹到 3，got %d", event.Done)
		}
		return
	}
	t.Fatal("应收到一条进度事件")
}

func TestReserveReportsActiveBackoff(t *testing.T) {
	limiter := newRequestLimiter(3, 0)
	limiter.backoffs["blocked.example"] = &requestBackoff{
		host: "blocked.example", until: time.Now().Add(30 * time.Second), status: http.StatusForbidden,
	}
	downloader := &Downloader{limiter: limiter}

	blocked := downloader.moduleReserveInfo("https://blocked.example/list", "foreground", false)
	if blocked.OK {
		t.Fatal("退避期内 reserve 应返回 ok=false")
	}
	if blocked.WaitMS <= 0 || blocked.Host != "blocked.example" {
		t.Fatalf("应给出剩余等待时间与域名，got %+v", blocked)
	}

	// 没在退避的域名照常放行：reserve 是查询，不是闸门。
	free := downloader.moduleReserveInfo("https://free.example/list", "foreground", false)
	if !free.OK || free.WaitMS != 0 {
		t.Fatalf("非退避域名应放行，got %+v", free)
	}
}

func TestReserveUsesBackgroundBucket(t *testing.T) {
	limiter := newRequestLimiter(3, 0)
	limiter.backoffs["fg.example"] = &requestBackoff{host: "fg.example", until: time.Now().Add(time.Minute), status: 429}
	limiter.backgroundBackoffs["bg.example"] = &requestBackoff{host: "bg.example", until: time.Now().Add(time.Minute), status: 403}
	downloader := &Downloader{limiter: limiter}

	// 后台请求只看后台退避表：前台被封不该拦住后台预取。
	if got := downloader.moduleReserveInfo("https://fg.example/", "background", true); !got.OK {
		t.Fatalf("后台桶不该读前台退避，got %+v", got)
	}
	if got := downloader.moduleReserveInfo("https://bg.example/", "background", true); got.OK {
		t.Fatalf("后台桶应读到后台退避，got %+v", got)
	}
}

func TestResolveRedirectsFollowsChain(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		switch request.URL.Path {
		case "/start":
			http.Redirect(writer, request, "/mid", http.StatusFound)
		case "/mid":
			http.Redirect(writer, request, "/end", http.StatusFound)
		default:
			_, _ = writer.Write([]byte("ok"))
		}
	}))
	defer server.Close()

	host := downloaderModuleHost{d: &Downloader{client: &http.Client{}}}
	result, err := host.ResolveRedirects(context.Background(), server.URL+"/start", 5, 3*time.Second, false)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasSuffix(result.Final, "/end") {
		t.Fatalf("最终地址应为 /end，got %s", result.Final)
	}
	if len(result.Chain) != 3 {
		t.Fatalf("应记录 3 跳，got %d（%v）", len(result.Chain), result.Chain)
	}
	if result.Status != http.StatusOK {
		t.Fatalf("最终状态应为 200，got %d", result.Status)
	}
}

func TestResolveRedirectsStopsAtMaxHops(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		http.Redirect(writer, request, "/next", http.StatusFound)
	}))
	defer server.Close()

	host := downloaderModuleHost{d: &Downloader{client: &http.Client{}}}
	result, err := host.ResolveRedirects(context.Background(), server.URL+"/start", 1, 3*time.Second, false)
	if err != nil {
		t.Fatal(err)
	}
	// 到上限不报错：模块至少要拿到「跳到这里为止」的地址与状态码。
	if result.Status != http.StatusFound {
		t.Fatalf("截断时应返回 302，got %d", result.Status)
	}
	if len(result.Chain) != 2 {
		t.Fatalf("一跳上限应记 2 个地址，got %d", len(result.Chain))
	}
}

func TestResolveRedirectsRejectsNonHTTP(t *testing.T) {
	host := downloaderModuleHost{d: &Downloader{client: &http.Client{}}}
	if _, err := host.ResolveRedirects(context.Background(), "ftp://example.com/x", 5, time.Second, false); err == nil {
		t.Fatal("非 http 地址应报错")
	}
}

func TestModulePolicyFallsBackToDefaults(t *testing.T) {
	host := downloaderModuleHost{d: &Downloader{}}
	retries, maxPages := host.ModulePolicy()
	if retries != moduleCallRetries || maxPages != defaultConfig().MaxPagesPerSort {
		t.Fatalf("零值配置应回落默认，got %d/%d", retries, maxPages)
	}

	// 用户在设置里调过的值要原样下发：模块据此决定翻几页。
	host = downloaderModuleHost{d: &Downloader{cfg: Config{Retries: 5, MaxPagesPerSort: 12}}}
	retries, maxPages = host.ModulePolicy()
	if retries != 5 || maxPages != 12 {
		t.Fatalf("应下发配置值，got %d/%d", retries, maxPages)
	}
}

func TestSeenSetEvictsOldest(t *testing.T) {
	var set moduleSeenSet
	ids := make([]string, 0, moduleSeenMax+100)
	for index := 0; index < moduleSeenMax+100; index++ {
		ids = append(ids, "id-"+strings.Repeat("0", 1)+itoa(index))
	}
	set.add(ids)
	if set.has(ids[0]) {
		t.Fatal("超出上限后最旧的 id 应被淘汰")
	}
	if !set.has(ids[len(ids)-1]) {
		t.Fatal("最新的 id 必须保留")
	}
	set.reset()
	if set.has(ids[len(ids)-1]) {
		t.Fatal("reset 后不该再记得任何 id")
	}
}

// itoa 避开 strconv 只为让测试文件少一个 import。
func itoa(value int) string {
	if value == 0 {
		return "0"
	}
	digits := []byte{}
	for value > 0 {
		digits = append([]byte{byte('0' + value%10)}, digits...)
		value /= 10
	}
	return string(digits)
}

func TestFetchHonoursBackgroundBucket(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		_, _ = writer.Write([]byte("ok"))
	}))
	defer server.Close()

	hostname := strings.Split(strings.TrimPrefix(server.URL, "http://"), ":")[0]
	limiter := newRequestLimiter(3, 0)
	// 只封后台桶：前台请求必须照常放行，否则「让出带宽」会变成「后台一律失败」。
	limiter.backgroundBackoffs[hostname] = &requestBackoff{
		host: hostname, until: time.Now().Add(time.Minute), status: http.StatusForbidden,
	}
	provider, err := newTestJSProvider(hostExtManifest(), []byte(`
module.exports.catalogPage = function(page, category) {
  var foreground = "ok";
  var background = "ok";
  try {
    host.fetch({url: "`+server.URL+`"});
  } catch (error) {
    foreground = "blocked";
  }
  try {
    host.fetch({url: "`+server.URL+`", background: true});
  } catch (error) {
    background = "blocked";
  }
  return {items: [{id: "ep-1", title: foreground + "/" + background, source: "host-ext"}], hasMore: false};
};`))
	if err != nil {
		t.Fatal(err)
	}
	provider.host = downloaderModuleHost{d: &Downloader{limiter: limiter, client: &http.Client{}}}

	if got := runCatalogPage(t, provider, 1, ""); got != "ok/blocked" {
		t.Fatalf("前台应放行、后台应被退避拦住，got %s", got)
	}
}

func TestReportProgressOmitsMessageCleanly(t *testing.T) {
	resetNativeEvents()
	t.Cleanup(resetNativeEvents)
	provider, err := newTestJSProvider(hostExtManifest(), []byte(`
module.exports.catalogPage = function(page, category) {
  host.reportProgress(2, 5);
  return {items: [{id: "ep-1", title: "ok", source: "host-ext"}], hasMore: false};
};`))
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := provider.CatalogPage(context.Background(), 1, ""); err != nil {
		t.Fatal(err)
	}
	for _, event := range drainEvents(t) {
		if event.Kind != eventKindProgress {
			continue
		}
		// 少传第三个参数不能变成字符串 "undefined"：那会直接显示在界面上。
		if event.Message != "" {
			t.Fatalf("省略 message 时应为空，got %q", event.Message)
		}
		return
	}
	t.Fatal("应收到一条进度事件")
}
