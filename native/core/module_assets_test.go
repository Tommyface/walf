package core

import (
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// writeAssetModule 在临时目录里造一个带内嵌媒体的模块，返回模块目录。
func writeAssetModule(t *testing.T, files map[string]string, assets []string) string {
	t.Helper()
	root := t.TempDir()
	for name, body := range files {
		path := filepath.Join(root, filepath.FromSlash(name))
		if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	manifest := moduleManifest{ID: "demo", Name: "Demo", Runtime: moduleRuntimeJS, API: 2, Assets: assets}
	_ = manifest
	return root
}

func TestNormalizeModuleAssetPath(t *testing.T) {
	cases := []struct {
		name    string
		raw     string
		want    string
		wantErr bool
	}{
		{"普通相对路径", "media/index.m3u8", "media/index.m3u8", false},
		{"清理多余斜杠", "media//index.m3u8", "media/index.m3u8", false},
		{"清理当前目录", "./media/seg-0.ts", "media/seg-0.ts", false},
		{"空路径", "", "", true},
		{"绝对路径", "/etc/passwd", "", true},
		{"反斜杠", `media\index.m3u8`, "", true},
		{"父级穿越", "../secret.ts", "", true},
		{"嵌套穿越", "media/../../secret.ts", "", true},
		{"不支持的扩展名", "media/main.js", "", true},
		{"无扩展名", "media/index", "", true},
	}
	for _, item := range cases {
		t.Run(item.name, func(t *testing.T) {
			got, err := normalizeModuleAssetPath(item.raw)
			if item.wantErr {
				if err == nil {
					t.Fatalf("应报错，got %q", got)
				}
				return
			}
			if err != nil || got != item.want {
				t.Fatalf("got (%q, %v)，want %q", got, err, item.want)
			}
		})
	}
}

func TestResolveModuleAssetWhitelist(t *testing.T) {
	root := writeAssetModule(t,
		map[string]string{
			"media/index.m3u8": "#EXTM3U\n",
			"media/seg-0.ts":   "segment",
			"secret.ts":        "not declared",
		},
		[]string{"media/index.m3u8", "media/seg-0.ts"},
	)
	manifest := moduleManifest{ID: "demo", Assets: []string{"media/index.m3u8", "media/seg-0.ts"}}

	if _, cleaned, err := resolveModuleAsset(root, "media/index.m3u8", manifest); err != nil || cleaned != "media/index.m3u8" {
		t.Fatalf("白名单内资产应通过：%v", err)
	}
	// 文件存在但未在 manifest.assets 声明：一律拒绝。
	if _, _, err := resolveModuleAsset(root, "secret.ts", manifest); err == nil {
		t.Fatal("未声明的资产应被拒绝")
	}
	// 声明了但磁盘上没有：拒绝。
	if _, _, err := resolveModuleAsset(root, "media/missing.ts", manifest); err == nil {
		t.Fatal("不存在的资产应被拒绝")
	}
	// 目录不是普通文件：拒绝。
	if err := os.Mkdir(filepath.Join(root, "media", "dir.ts"), 0o700); err != nil {
		t.Fatal(err)
	}
	manifestWithDir := moduleManifest{ID: "demo", Assets: []string{"media/dir.ts"}}
	if _, _, err := resolveModuleAsset(root, "media/dir.ts", manifestWithDir); err == nil {
		t.Fatal("目录不应被当作资产")
	}
}

func TestResolveModuleAssetRejectsSymlink(t *testing.T) {
	root := writeAssetModule(t, map[string]string{"media/index.m3u8": "#EXTM3U\n"}, []string{"media/link.ts"})
	outside := filepath.Join(t.TempDir(), "outside.ts")
	if err := os.WriteFile(outside, []byte("outside"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(root, "media", "link.ts")); err != nil {
		t.Skipf("当前环境不支持符号链接：%v", err)
	}
	manifest := moduleManifest{ID: "demo", Assets: []string{"media/link.ts"}}
	if _, _, err := resolveModuleAsset(root, "media/link.ts", manifest); err == nil {
		t.Fatal("符号链接应被拒绝")
	}
}

func TestValidateModuleAssetsWarnings(t *testing.T) {
	if got := validateModuleAssets(moduleManifest{ID: "demo"}); len(got) != 0 {
		t.Fatalf("未声明资产不应有告警，got %v", got)
	}
	got := validateModuleAssets(moduleManifest{ID: "demo", Assets: []string{"media/a.ts", "../b.ts", "media/a.ts"}})
	if len(got) != 1 {
		t.Fatalf("非法与重复声明应合并为一条告警，got %v", got)
	}
	many := make([]string, moduleAssetMaxCount+1)
	for index := range many {
		many[index] = "media/a.ts"
	}
	if got := validateModuleAssets(moduleManifest{ID: "demo", Assets: many}); len(got) != 1 {
		t.Fatalf("超量声明应有一条告警，got %v", got)
	}
}

func TestAttachModuleAssetRejectsUndeclared(t *testing.T) {
	root := writeAssetModule(t, map[string]string{"media/index.m3u8": "#EXTM3U\n"}, nil)
	module := &jsModule{manifest: moduleManifest{ID: "demo", Assets: []string{"media/index.m3u8"}}, dir: root}

	// 未声明 asset 的媒体原样返回，不受影响。
	plain, err := attachModuleAsset(module, providerMedia{URL: "https://example.com/a.m3u8"})
	if err != nil || plain.hasLocalAsset() {
		t.Fatalf("未声明 asset 不应受影响：%v", err)
	}
	// 声明了但不在白名单：报错，不静默降级成网络地址。
	if _, err := attachModuleAsset(module, providerMedia{Asset: "secret.ts"}); err == nil {
		t.Fatal("未声明的资产应报错")
	}
	// 合法声明：填入磁盘路径。
	media, err := attachModuleAsset(module, providerMedia{Asset: "media/index.m3u8"})
	if err != nil || !media.hasLocalAsset() {
		t.Fatalf("合法资产应可用：%v", err)
	}
	if media.assetRoot != root || media.assetManifest == nil {
		t.Fatal("资产会话上下文应填入模块目录与清单")
	}
	// Variants 同样要校验。
	media, err = attachModuleAsset(module, providerMedia{
		Asset:    "media/index.m3u8",
		Variants: []providerMedia{{Asset: "secret.ts"}},
	})
	if err == nil {
		t.Fatal("Variants 中的非法资产应报错")
	}
	_ = media
}

// TestStreamServesLocalAsset 验证内嵌播放列表经本地流服务重写后，
// 相对分片引用被解析成模块内资产，而不是发起任何网络请求。
func TestStreamServesLocalAsset(t *testing.T) {
	playlist := "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:2\n#EXTINF:2.0,\nseg-0.ts\n#EXT-X-ENDLIST\n"
	root := writeAssetModule(t,
		map[string]string{"media/index.m3u8": playlist, "media/seg-0.ts": "segment-bytes"},
		[]string{"media/index.m3u8", "media/seg-0.ts"},
	)
	module := &jsModule{manifest: moduleManifest{ID: "demo", Assets: []string{"media/index.m3u8", "media/seg-0.ts"}}, dir: root}
	media, err := attachModuleAsset(module, providerMedia{Asset: "media/index.m3u8"})
	if err != nil {
		t.Fatal(err)
	}

	stream, err := newNativeStreamServer(&Downloader{})
	if err != nil {
		t.Skipf("当前环境无法监听本地端口：%v", err)
	}
	t.Cleanup(func() { _ = stream.server.Close() })

	entryURL, token := stream.nativeOpen(media)
	if token == "" {
		t.Fatal("应创建播放会话")
	}

	// 播放列表：分片引用应被重写成本地流地址。
	body := fetchStream(t, entryURL)
	if !strings.HasPrefix(body, "#EXTM3U") {
		t.Fatalf("应返回播放列表，got %q", body)
	}
	if strings.Contains(body, "seg-0.ts") && !strings.Contains(body, stream.address) {
		t.Fatal("分片引用应被重写")
	}
	if strings.Contains(body, "data:") {
		t.Fatal("不应退化成 data: 内联")
	}

	// 分片：应能直接读到模块目录里的字节。
	rewritten := ""
	for _, line := range strings.Split(body, "\n") {
		if line != "" && !strings.HasPrefix(line, "#") {
			rewritten = strings.TrimSpace(line)
			break
		}
	}
	if rewritten == "" {
		t.Fatal("重写后的播放列表应包含分片地址")
	}
	if got := fetchStream(t, rewritten); got != "segment-bytes" {
		t.Fatalf("分片内容不符：%q", got)
	}
}

// TestStreamRejectsLocalAssetOutsideModule 验证播放列表里的外部引用被拒绝，
// 模块无法借内嵌播放列表绕过离线约束。
func TestStreamRejectsLocalAssetOutsideModule(t *testing.T) {
	playlist := "#EXTM3U\n#EXTINF:2.0,\nhttps://evil.example/seg.ts\n#EXT-X-ENDLIST\n"
	root := writeAssetModule(t, map[string]string{"media/index.m3u8": playlist}, []string{"media/index.m3u8"})
	module := &jsModule{manifest: moduleManifest{ID: "demo", Assets: []string{"media/index.m3u8"}}, dir: root}
	media, err := attachModuleAsset(module, providerMedia{Asset: "media/index.m3u8"})
	if err != nil {
		t.Fatal(err)
	}
	stream, err := newNativeStreamServer(&Downloader{})
	if err != nil {
		t.Skipf("当前环境无法监听本地端口：%v", err)
	}
	t.Cleanup(func() { _ = stream.server.Close() })

	entryURL, _ := stream.nativeOpen(media)
	response, err := http.Get(entryURL)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusOK {
		t.Fatal("外部引用应导致重写失败，而不是放行")
	}
}

func fetchStream(t *testing.T, address string) string {
	t.Helper()
	response, err := http.Get(address)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("HTTP %d", response.StatusCode)
	}
	body, err := io.ReadAll(response.Body)
	if err != nil {
		t.Fatal(err)
	}
	return string(body)
}
