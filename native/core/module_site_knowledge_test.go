package core

import (
	"testing"
)

// withManifests 临时替换模块注册表，测试结束后自动还原。
func withManifests(t *testing.T, manifests ...moduleManifest) {
	t.Helper()
	saved := moduleRegistry.modules
	t.Cleanup(func() { moduleRegistry.modules = saved })
	modules := map[string]*jsModule{}
	for _, manifest := range manifests {
		modules[manifest.ID] = &jsModule{manifest: manifest}
	}
	moduleRegistry.modules = modules
}

func TestModuleCoverRefererFor(t *testing.T) {
	withManifests(t, moduleManifest{
		ID: "alpha", Name: "A", Version: "1.0.0", Runtime: moduleRuntimeJS, API: 2,
		CoverReferers: []moduleCoverReferer{
			{Match: []string{"zdmhyg.cn", "pic.tuafjz.cn"}, Referer: "https://alpha.example/"},
			{Match: []string{"tideember.cc"}},
		},
	})

	cases := []struct {
		name    string
		source  string
		address string
		want    string
		matched bool
	}{
		{"子域命中", "alpha", "https://cdn.zdmhyg.cn/a.jpg", "https://alpha.example/", true},
		{"精确命中", "alpha", "https://pic.tuafjz.cn/a.jpg", "https://alpha.example/", true},
		{"未写 referer 时留空", "alpha", "https://tideember.cc/a.jpg", "", true},
		{"未声明域名不命中", "alpha", "https://other.com/a.jpg", "", false},
		{"其他源不命中", "beta", "https://cdn.zdmhyg.cn/a.jpg", "", false},
		{"非法地址不命中", "alpha", "://bad", "", false},
	}
	for _, item := range cases {
		t.Run(item.name, func(t *testing.T) {
			got, matched := moduleCoverRefererFor(item.source, item.address)
			if matched != item.matched || got != item.want {
				t.Fatalf("got (%q, %v)，want (%q, %v)", got, matched, item.want, item.matched)
			}
		})
	}
}

func TestModuleCoverRefererFallbackReferer(t *testing.T) {
	if got := moduleCoverRefererFallbackReferer("https://tideember.cc/path/a.jpg"); got != "https://tideember.cc/" {
		t.Fatalf("got %q", got)
	}
	if got := moduleCoverRefererFallbackReferer("://bad"); got != "" {
		t.Fatalf("非法地址应返回空，got %q", got)
	}
}

func TestModuleProtectedCdn(t *testing.T) {
	withManifests(t, moduleManifest{
		ID: "alpha", Name: "A", Version: "1.0.0", Runtime: moduleRuntimeJS, API: 2,
		ProtectedCdn: []string{"tuafjz.cn", "zdmhyg.cn"},
	})
	for _, host := range []string{"tuafjz.cn", "tp.tuafjz.cn", "ZDMHYG.CN", "a.b.zdmhyg.cn"} {
		if !moduleProtectedCdn(host) {
			t.Fatalf("%q 应命中", host)
		}
	}
	for _, host := range []string{"example.com", "notuafjz.cn", ""} {
		if moduleProtectedCdn(host) {
			t.Fatalf("%q 不应命中", host)
		}
	}
}

func TestModuleProtectedCdnEmptyWhenNoManifest(t *testing.T) {
	withManifests(t)
	if moduleProtectedCdn("tuafjz.cn") {
		t.Fatal("无模块声明时不应命中任何域名")
	}
}

func TestModuleVipMetadata(t *testing.T) {
	withManifests(t, moduleManifest{
		ID: "alpha", Name: "A", Version: "1.0.0", Runtime: moduleRuntimeJS, API: 2,
		Capabilities: []string{"catalog", "vipMetadata"},
	})
	if !moduleVipMetadata("alpha") {
		t.Fatal("声明 vipMetadata 的源应返回 true")
	}
	if moduleVipMetadata("beta") {
		t.Fatal("未声明的源应返回 false")
	}
}

func TestRepairModuleLegacyCover(t *testing.T) {
	withManifests(t, moduleManifest{
		ID: "alpha", Name: "A", Version: "1.0.0", Runtime: moduleRuntimeJS, API: 2,
		LegacyCover: &moduleLegacyCover{
			Base: "https://base.example/",
			PrefixHosts: map[string]string{
				"upload/":    "https://pic.example/",
				"upload_01/": "https://pic01.example/",
			},
			StripHosts: []string{"old.example"},
		},
	})

	cases := []struct {
		name    string
		address string
		want    string
	}{
		{"兜底 base", "abc.jpg", "https://base.example/abc.jpg"},
		{"带前导斜杠", "/abc.jpg", "https://base.example/abc.jpg"},
		{"前缀命中", "upload/x.jpg", "https://pic.example/upload/x.jpg"},
		{"更长前缀优先", "upload_01/x.jpg", "https://pic01.example/upload_01/x.jpg"},
		{"协议相对地址", "//old.example/upload/x.jpg", "https://pic.example/upload/x.jpg"},
		{"剥离下线 CDN", "https://old.example/upload/x.jpg", "https://pic.example/upload/x.jpg"},
		{"保留正常绝对地址", "https://keep.example/x.jpg", "https://keep.example/x.jpg"},
		{"拒绝路径穿越", "../../etc/passwd", ""},
	}
	for _, item := range cases {
		t.Run(item.name, func(t *testing.T) {
			if got := repairModuleLegacyCover("alpha", item.address); got != item.want {
				t.Fatalf("got %q，want %q", got, item.want)
			}
		})
	}
}

func TestRepairModuleLegacyCoverWithoutRule(t *testing.T) {
	withManifests(t, moduleManifest{
		ID: "alpha", Name: "A", Version: "1.0.0", Runtime: moduleRuntimeJS, API: 2,
	})
	// 未声明 legacyCover 的源：地址原样返回，宿主不再替任何源猜测 CDN。
	if got := repairModuleLegacyCover("alpha", "upload/x.jpg"); got != "upload/x.jpg" {
		t.Fatalf("got %q", got)
	}
}

func TestHostMatchesDomain(t *testing.T) {
	cases := []struct {
		host, domain string
		want         bool
	}{
		{"a.example.com", "example.com", true},
		{"example.com", "example.com", true},
		{"EXAMPLE.com.", "example.com", true},
		{"notexample.com", "example.com", false},
		{"example.com", "", false},
		{"", "example.com", false},
	}
	for _, item := range cases {
		if got := hostMatchesDomain(item.host, item.domain); got != item.want {
			t.Fatalf("hostMatchesDomain(%q, %q) = %v，want %v", item.host, item.domain, got, item.want)
		}
	}
}

func TestModuleCoverMirrors(t *testing.T) {
	withManifests(t, moduleManifest{
		ID: "alpha", Name: "A", Version: "1.0.0", Runtime: moduleRuntimeJS, API: 2,
		CoverMirrors: map[string][]string{
			"pic.adjykj.com": {"new.adjykj.com", "image.adjykj.com"},
		},
	})
	got := moduleCoverMirrors("pic.adjykj.com")
	if len(got) != 2 || got[0] != "new.adjykj.com" || got[1] != "image.adjykj.com" {
		t.Fatalf("镜像顺序不符：%v", got)
	}
	if moduleCoverMirrors("other.com") != nil {
		t.Fatal("未声明的 host 不应有镜像")
	}
}

