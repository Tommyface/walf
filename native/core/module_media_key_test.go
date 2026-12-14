package core

import (
	"context"
	"encoding/hex"
	"strings"
	"testing"
)

const mediaKeyModuleCode = `
module.exports = {
	async categories() { return [{ id: "", name: "全部" }]; },
	async catalogPage() { return { items: [], hasMore: false }; },
	async search() { return { items: [], hasMore: false }; },
	async detail(args) { return { id: args.id, title: "密钥短剧" }; },
	async resolveMedia(args) {
		if (args.dramaTitle === "bad") {
			return { url: "https://example.invalid/v.m3u8", cencKey: "MDEyMzQ1Njc=" };
		}
		if (args.dramaTitle === "variantBad") {
			return { url: "https://example.invalid/master.m3u8", variants: [
				{ url: "https://example.invalid/v.m3u8", cencKey: "MDEyMzQ1Njc=" }
			] };
		}
		if (args.dramaTitle === "plain") {
			return { url: "https://example.invalid/v.m3u8" };
		}
		return {
			url: "https://example.invalid/master.m3u8",
			cencKey: "MDEyMzQ1Njc4OWFiY2RlZg==",
			variants: [{ url: "https://example.invalid/v.m3u8", cencKey: "MDEyMzQ1Njc4OWFiY2RlZg==" }]
		};
	}
};
`

func mediaKeyProvider(t *testing.T) *jsProvider {
	t.Helper()
	module, err := parseModule(apiManifest(t, 2), []byte(mediaKeyModuleCode), t.TempDir())
	if err != nil {
		t.Fatalf("解析模块失败：%v", err)
	}
	return module.active
}

func TestModuleCENCKeyPassesThrough(t *testing.T) {
	media, err := mediaKeyProvider(t).ResolveMedia(context.Background(), Task{DramaTitle: "ok"})
	if err != nil {
		t.Fatalf("解析 cencKey 失败：%v", err)
	}
	want := "0123456789abcdef"
	if string(media.CENCKey) != want {
		t.Fatalf("CENCKey = %q，期望 %q", media.CENCKey, want)
	}
	if len(media.Variants) != 1 || string(media.Variants[0].CENCKey) != want {
		t.Fatalf("variants 未透传 cencKey：%+v", media.Variants)
	}
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	media.Playlist = "#EXTM3U\n#EXT-X-ENDLIST\n"
	plan, err := engine.nativeOpenPlayback(context.Background(), nativePlaybackChoices(media, 0))
	if err != nil {
		t.Fatalf("生成播放计划失败：%v", err)
	}
	if plan.Key != hex.EncodeToString([]byte(want)) {
		t.Fatalf("decryptionKey = %q，期望 %q", plan.Key, hex.EncodeToString([]byte(want)))
	}
}

func TestModuleCENCKeyAbsentKeepsPlanEmpty(t *testing.T) {
	media, err := mediaKeyProvider(t).ResolveMedia(context.Background(), Task{DramaTitle: "plain"})
	if err != nil {
		t.Fatalf("缺省 cencKey 不应报错：%v", err)
	}
	if len(media.CENCKey) != 0 {
		t.Fatalf("缺省 cencKey 应为空，得到 %q", media.CENCKey)
	}
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	media.Playlist = "#EXTM3U\n#EXT-X-ENDLIST\n"
	plan, err := engine.nativeOpenPlayback(context.Background(), nativePlaybackChoices(media, 0))
	if err != nil {
		t.Fatalf("生成播放计划失败：%v", err)
	}
	if plan.Key != "" {
		t.Fatalf("缺省 cencKey 时 decryptionKey 应为空，得到 %q", plan.Key)
	}
}

func TestModuleCENCKeyRejectsInvalidLength(t *testing.T) {
	provider := mediaKeyProvider(t)
	for _, kind := range []string{"bad", "variantBad"} {
		_, err := provider.ResolveMedia(context.Background(), Task{DramaTitle: kind})
		if err == nil || !strings.Contains(err.Error(), "cencKey") {
			t.Fatalf("%s 应因 cencKey 长度无效报错，得到 %v", kind, err)
		}
	}
}
