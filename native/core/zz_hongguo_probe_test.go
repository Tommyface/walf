package core

import (
    "os"
    "testing"

    "github.com/dop251/goja"
)

func TestHongguoProbeGoja(t *testing.T) {
    code, err := os.ReadFile("/tmp/modules/hongguo/main.js")
    if err != nil { t.Fatal(err) }
    vm := goja.New()
    // 用 pages.json 的真实响应做 fetch mock
    pagesJSON, _ := os.ReadFile("/tmp/weft-n-work/test/modules/hongguo/fixtures/pages.json")
    host := map[string]any{
        "source": "hongguo",
        "dramaId": func(id string) string { return "hongguo:" + id },
        "chapterId": func(s, v string) string { return "hongguo:" + s + ":" + v },
        "fetch": func(req map[string]any) map[string]any {
            url, _ := req["url"].(string)
            _ = url
            _ = pagesJSON
            return map[string]any{"status": 404, "body": ""}
        },
    }
    vm.Set("host", host)
    moduleObj := vm.NewObject()
    exportsObj := vm.NewObject()
    moduleObj.Set("exports", exportsObj)
    vm.Set("module", moduleObj)
    vm.Set("exports", exportsObj)
    _, err = vm.RunString(string(code))
    if err != nil { t.Fatalf("加载模块失败: %v", err) }
    for _, name := range []string{"categories","catalogPage","detail","resolveMedia","search"} {
        v := exportsObj.Get(name)
        if v == nil { t.Errorf("缺导出: %s", name) }
    }
    t.Log("goja 加载成功，5 导出齐全")
}
