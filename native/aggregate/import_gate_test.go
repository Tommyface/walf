package aggregate

import (
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// 聚合包必须能脱离 IPC、下载器、模块运行时单独编译与测试。
// 这条门禁把「以后有人图省事 import core」挡在提交前：
// 只要出现非标准库依赖，测试立刻失败。
func TestAggregateImportsStandardLibraryOnly(t *testing.T) {
	entries, err := os.ReadDir(".")
	if err != nil {
		t.Fatalf("读取目录失败：%v", err)
	}
	fset := token.NewFileSet()
	scanned := 0
	for _, entry := range entries {
		name := entry.Name()
		if entry.IsDir() || !strings.HasSuffix(name, ".go") || strings.HasSuffix(name, "_test.go") {
			continue
		}
		file, parseErr := parser.ParseFile(fset, filepath.Clean(name), nil, parser.ImportsOnly)
		if parseErr != nil {
			t.Fatalf("解析 %s 失败：%v", name, parseErr)
		}
		scanned++
		for _, spec := range file.Imports {
			path := strings.Trim(spec.Path.Value, `"`)
			if path == "" {
				t.Fatalf("%s 存在空 import", name)
			}
			// 标准库路径不带点，也不以模块名开头。
			if strings.Contains(path, ".") || strings.HasPrefix(path, "weft") {
				t.Fatalf("%s 引入了非标准库依赖 %q", name, path)
			}
		}
	}
	if scanned < 3 {
		t.Fatalf("只扫到 %d 个文件，门禁失效", scanned)
	}
}
