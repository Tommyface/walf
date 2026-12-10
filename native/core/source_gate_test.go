package core

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

var sourceSwitchPatterns = []*regexp.Regexp{
	regexp.MustCompile(`^\s*switch\s+source\s*\{`),
	regexp.MustCompile(`^\s*switch\s+canonicalProviderSource\(`),
	regexp.MustCompile(`^\s*switch\s+board\.Source\s*\{`),
}

func TestNoSourceSwitchInDispatchCode(t *testing.T) {
	entries, err := os.ReadDir(".")
	if err != nil {
		t.Fatalf("读取源码目录失败：%v", err)
	}
	scanned := 0
	for _, entry := range entries {
		name := entry.Name()
		if entry.IsDir() || !strings.HasSuffix(name, ".go") || strings.HasSuffix(name, "_test.go") {
			continue
		}
		body, readErr := os.ReadFile(filepath.Clean(name))
		if readErr != nil {
			t.Fatalf("读取 %s 失败：%v", name, readErr)
		}
		scanned++
		for index, line := range strings.Split(string(body), "\n") {
			for _, pattern := range sourceSwitchPatterns {
				if pattern.MatchString(line) {
					t.Fatalf("%s:%d 仍在按源 switch：%s", name, index+1, strings.TrimSpace(line))
				}
			}
		}
	}
	if scanned < 100 {
		t.Fatalf("只扫到 %d 个文件，门禁失效", scanned)
	}
}

func TestMediaSchemeTableShape(t *testing.T) {
	if len(mediaSchemeTable) == 0 {
		t.Fatalf("播放协议表为空")
	}
	for _, scheme := range mediaSchemeTable {
		if scheme.prefix == "" || !strings.Contains(scheme.prefix, "://") {
			t.Fatalf("播放协议表存在非法前缀 %q", scheme.prefix)
		}
		if scheme.resolve == nil {
			t.Fatalf("播放协议 %q 没有解析实现", scheme.prefix)
		}
	}
	custom := 0
	for _, scheme := range mediaSchemeTable {
		if scheme.applicable != nil {
			custom++
		}
	}
	if custom == 0 {
		t.Fatalf("播放协议表缺少带源判定的条目（苹果CMS）")
	}
}

func TestRankingPageTableShape(t *testing.T) {
	known := map[string]bool{}
	for _, target := range sourceAliasTable {
		known[target] = true
	}
	for source, fetch := range rankingPageTable {
		if !known[source] {
			t.Fatalf("榜单页表里的 %q 不在别名表里", source)
		}
		if fetch == nil {
			t.Fatalf("榜单页表 %q 为空实现", source)
		}
	}
}

func TestResolveProviderMediaHasNoSourceBranches(t *testing.T) {
	src := readCoreSourceForTest(t, "provider_media.go")
	start := indexOf(src, "func (d *Downloader) resolveProviderMedia(")
	if start < 0 {
		t.Fatal("找不到 resolveProviderMedia")
	}
	rest := src[start+1:]
	body := rest
	if end := indexOf(rest, "\nfunc "); end >= 0 {
		body = rest[:end]
	}
	if contains(body, "chapter.Source == source") {
		t.Error("resolveProviderMedia 又出现了 chapter.Source == sourceXxx 分支")
	}
	if contains(body, "strings.HasPrefix(chapter.VideoURL") {
		t.Error("resolveProviderMedia 又出现了按协议前缀的 if 分支，应查 mediaSchemeTable")
	}
}
