package core

import (
	"context"
	"testing"
)

// host.parse 与 host.crypto 是命名空间写法；扁平写法必须继续可用，
// 已导入的 22 个模块全在用扁平写法，命名空间只是给新模块少写点代码。
func TestHostParseAndCryptoNamespaces(t *testing.T) {
	manifest := moduleManifest{
		ID: "host-ns", Name: "命名空间", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false),
	}
	code := []byte(`
module.exports.catalogPage = function() {
	const parsed = host.parse.json('{"list":[{"id":7,"title":"命名空间"}]}');
	const matched = host.parse.match("<b>标题</b>", "<b>(.*?)</b>");
	const texts = host.parse.all("a1 a2 a3", "a[0-9]");
	const plain = host.parse.text("<i>文本&amp;符号</i>");
	const cryptoNs = host.crypto.md5("abc");
	const flat = host.md5("abc");
	return {
		items: [{
			id: String(parsed.list[0].id),
			title: matched + "|" + plain + "|" + texts.join(",")
		}],
		hasMore: cryptoNs.length === 16 && flat.length === 16 && cryptoNs[0] === flat[0]
	};
};
`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}
	var result struct {
		Items []struct {
			ID    string `json:"id"`
			Title string `json:"title"`
		} `json:"items"`
		HasMore bool `json:"hasMore"`
	}
	if err := provider.call(context.Background(), "catalogPage", &result, map[string]any{"page": 1}); err != nil {
		t.Fatalf("命名空间调用失败：%v", err)
	}
	if len(result.Items) != 1 || result.Items[0].ID != "7" {
		t.Fatalf("host.parse.json 结果不符：%+v", result)
	}
	want := "<b>标题</b>|文本&符号|a1,a2,a3"
	if result.Items[0].Title != want {
		t.Fatalf("解析结果 %q，期望 %q", result.Items[0].Title, want)
	}
	if !result.HasMore {
		t.Fatalf("host.crypto.md5 与 host.md5 应返回同样的 16 字节")
	}
}

func TestHostParseRejectsBadInput(t *testing.T) {
	manifest := moduleManifest{
		ID: "host-bad", Name: "错误输入", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2, Adult: boolPtr(false),
	}
	code := []byte(`
module.exports.catalogPage = function() {
	host.parse.json("{oops");
	return { items: [], hasMore: false };
};
`)
	provider, err := newTestJSProvider(manifest, code)
	if err != nil {
		t.Fatal(err)
	}
	var out any
	err = provider.call(context.Background(), "catalogPage", &out, map[string]any{"page": 1})
	if err == nil {
		t.Fatal("非法 JSON 应抛错")
	}
}
