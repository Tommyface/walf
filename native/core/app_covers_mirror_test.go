package core

import "testing"

// 镜像关系已下沉为 manifest 的 coverMirrors 字段，宿主只做「换 host、
// 保留路径与查询串」的通用拼接。这里用夹具声明三镜像互备，验的是宿主逻辑，
// 不再依赖硬编码的域名表。
func withCoverMirrorFixture(t *testing.T) {
	t.Helper()
	withManifests(t, moduleManifest{
		ID: "mirror-fixture", Name: "镜像夹具", Version: "1.0.0",
		Runtime: moduleRuntimeJS, API: 2,
		CoverMirrors: map[string][]string{
			"pic.adjykj.com":   {"new.adjykj.com", "image.adjykj.com"},
			"new.adjykj.com":   {"pic.adjykj.com", "image.adjykj.com"},
			"image.adjykj.com": {"pic.adjykj.com", "new.adjykj.com"},
		},
	})
}

func TestNativeCoverMirrorAddresses(t *testing.T) {
	withCoverMirrorFixture(t)
	cases := []struct {
		name   string
		input  string
		expect int
		first  string
	}{
		{
			name:   "首选 host 换出两个镜像",
			input:  "https://pic.adjykj.com/upload_01/upload/x.jpg?auth_key=1-0-0-abc",
			expect: 3,
			first:  "https://pic.adjykj.com/upload_01/upload/x.jpg?auth_key=1-0-0-abc",
		},
		{
			name:   "镜像 host 也能换",
			input:  "https://new.adjykj.com/a.jpg?auth_key=1",
			expect: 3,
			first:  "https://new.adjykj.com/a.jpg?auth_key=1",
		},
		{
			name:   "无关 host 不动",
			input:  "https://www.zywest263.com/upload/x.jpg",
			expect: 1,
			first:  "https://www.zywest263.com/upload/x.jpg",
		},
		{
			name:   "相对地址不动",
			input:  "/upload/x.jpg",
			expect: 1,
			first:  "/upload/x.jpg",
		},
	}
	for _, c := range cases {
		got := nativeCoverMirrorAddresses(c.input)
		if len(got) != c.expect {
			t.Fatalf("%s：期望 %d 个候选，实际 %d（%v）", c.name, c.expect, len(got), got)
		}
		if got[0] != c.first {
			t.Fatalf("%s：首个候选应为原地址，实际 %s", c.name, got[0])
		}
	}
}

func TestNativeCoverMirrorKeepsQuery(t *testing.T) {
	withCoverMirrorFixture(t)
	got := nativeCoverMirrorAddresses("https://pic.adjykj.com/p/x.jpg?auth_key=1796526701-0-0-hash")
	for _, address := range got {
		if !hasSuffix(address, "auth_key=1796526701-0-0-hash") {
			t.Fatalf("镜像地址丢了签名参数：%s", address)
		}
	}
	if got[1] != "https://new.adjykj.com/p/x.jpg?auth_key=1796526701-0-0-hash" {
		t.Fatalf("第二个候选不对：%s", got[1])
	}
}

// 未声明 coverMirrors 时只试原地址：宿主不再替任何源猜测镜像。
func TestNativeCoverMirrorAddressesWithoutDeclaration(t *testing.T) {
	withManifests(t)
	got := nativeCoverMirrorAddresses("https://pic.adjykj.com/p/x.jpg?auth_key=1")
	if len(got) != 1 || got[0] != "https://pic.adjykj.com/p/x.jpg?auth_key=1" {
		t.Fatalf("未声明时应只返回原地址，实际 %v", got)
	}
}

func hasSuffix(s, suffix string) bool {
	return len(s) >= len(suffix) && s[len(s)-len(suffix):] == suffix
}
