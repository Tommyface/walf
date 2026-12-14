package core

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"os"
	"path/filepath"
	"testing"
)

func TestCompareModuleVersion(t *testing.T) {
	cases := []struct {
		a, b string
		want int // -1: a<b, 0: a==b, 1: a>b（用符号比较）
	}{
		{"1.2.3", "1.2.2", 1},
		{"1.2.2", "1.2.3", -1},
		{"1.2", "1.2.0", 0},
		{"2.0", "1.99", 1},
		{"1.10", "1.9", 1},
		{"0.3.88+187", "0.3.87+186", 1},
		{"1.7.14+93", "1.7.14+92", 1},
		{"abc", "0", 0},
	}
	for _, tc := range cases {
		got := compareModuleVersion(tc.a, tc.b)
		if (got > 0) != (tc.want > 0) || (got < 0) != (tc.want < 0) || (got == 0) != (tc.want == 0) {
			t.Errorf("compareModuleVersion(%q, %q) = %d, 期望符号 %d", tc.a, tc.b, got, tc.want)
		}
	}
}

func TestVerifyUpdateSignature(t *testing.T) {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	candidate := moduleUpdateCandidate{
		ID:         "hongguo",
		Version:    "1.2.3",
		MainSha256: "abcdef0123456789",
	}
	payload := moduleSignaturePayload(candidate.ID, candidate.Version, candidate.MainSha256)
	candidate.Signature = base64.StdEncoding.EncodeToString(ed25519.Sign(priv, []byte(payload)))

	oldKey := nativeModuleUpdatePubKey
	nativeModuleUpdatePubKey = base64.StdEncoding.EncodeToString(pub)
	defer func() { nativeModuleUpdatePubKey = oldKey }()

	if err := verifyUpdateSignature(candidate); err != nil {
		t.Fatalf("正确签名应通过：%v", err)
	}
	bad := candidate
	bad.Version = "9.9.9" // 篡改版本后签名必须失败
	if err := verifyUpdateSignature(bad); err == nil {
		t.Fatal("篡改版本后签名仍通过，验签无效")
	}
}

func TestRemovedModulePersistence(t *testing.T) {
	dir := t.TempDir()
	if loadRemovedModules(dir)["hongguo"] {
		t.Fatal("初始状态不应有卸载标记")
	}
	if err := markModuleRemoved(dir, "Hongguo"); err != nil {
		t.Fatal(err)
	}
	if !loadRemovedModules(dir)["hongguo"] {
		t.Fatal("卸载标记应写入并归一化小写")
	}
	if err := unmarkModuleRemoved(dir, "hongguo"); err != nil {
		t.Fatal(err)
	}
	if loadRemovedModules(dir)["hongguo"] {
		t.Fatal("重新安装后卸载标记应清除")
	}
}

func TestRemovedFileUnderModuleRoot(t *testing.T) {
	dir := t.TempDir()
	if got := moduleRemovedFile(dir); got != filepath.Join(moduleRoot(dir), moduleRemovedFileName) {
		t.Fatalf("卸载标记路径不对：%s", got)
	}
	if _, err := os.Stat(filepath.Dir(moduleRemovedFile(dir))); err == nil {
		t.Fatal("未写入前目录不应存在")
	}
}

func TestCloudUpdateDisabledByDefault(t *testing.T) {
	oldURL, oldKey := nativeModuleUpdateURL, nativeModuleUpdatePubKey
	nativeModuleUpdateURL, nativeModuleUpdatePubKey = "", ""
	defer func() { nativeModuleUpdateURL, nativeModuleUpdatePubKey = oldURL, oldKey }()
	if cloudUpdateEnabled() {
		t.Fatal("未配置 URL/公钥时云更新必须关闭")
	}
	nativeModuleUpdateURL = "https://up.example.com/registry.json"
	if cloudUpdateEnabled() {
		t.Fatal("仅有 URL、缺公钥时云更新必须关闭")
	}
	nativeModuleUpdatePubKey = base64.StdEncoding.EncodeToString(make([]byte, ed25519.PublicKeySize))
	if !cloudUpdateEnabled() {
		t.Fatal("URL 与公钥齐全时云更新应开启")
	}
}

func TestCheckModuleUpdatesDisabledReturnsEmpty(t *testing.T) {
	oldURL, oldKey := nativeModuleUpdateURL, nativeModuleUpdatePubKey
	nativeModuleUpdateURL, nativeModuleUpdatePubKey = "", ""
	defer func() { nativeModuleUpdateURL, nativeModuleUpdatePubKey = oldURL, oldKey }()
	items, err := (&nativeEngine{}).checkModuleUpdates()
	if err != nil {
		t.Fatalf("关闭状态不应报错：%v", err)
	}
	if len(items) != 0 {
		t.Fatalf("关闭状态应返回空列表，得到 %d", len(items))
	}
}

// TestVerifyRegistryEntrySignature 覆盖注册表安装的签名闸：
// 公钥为空时兼容旧清单；公钥就位后，缺签名、格式错、任一字段被篡改都必须拒绝。
func TestVerifyRegistryEntrySignature(t *testing.T) {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	entry := moduleRegistryEntry{
		ID:         "hongguo",
		Version:    "1.2.3",
		MainSha256: "abcdef0123456789",
	}
	payload := moduleSignaturePayload(entry.ID, entry.Version, entry.MainSha256)
	entry.Signature = base64.StdEncoding.EncodeToString(ed25519.Sign(priv, []byte(payload)))

	oldKey := nativeModuleUpdatePubKey
	defer func() { nativeModuleUpdatePubKey = oldKey }()

	// 公钥为空：旧清单没有 signature 字段也必须装得上。
	nativeModuleUpdatePubKey = ""
	if err := verifyRegistryEntrySignature(moduleRegistryEntry{ID: "hongguo", Version: "1.2.3"}); err != nil {
		t.Fatalf("公钥为空时应兼容旧清单：%v", err)
	}

	nativeModuleUpdatePubKey = base64.StdEncoding.EncodeToString(pub)
	if err := verifyRegistryEntrySignature(entry); err != nil {
		t.Fatalf("正确签名应通过：%v", err)
	}

	// 缺签名：公钥已注入却没签名，说明清单不是发布方签发的。
	missing := entry
	missing.Signature = ""
	if err := verifyRegistryEntrySignature(missing); err == nil {
		t.Fatal("缺签名应拒绝安装")
	}

	// 格式非法。
	malformed := entry
	malformed.Signature = "not-base64!!"
	if err := verifyRegistryEntrySignature(malformed); err == nil {
		t.Fatal("签名格式非法应拒绝安装")
	}
	short := entry
	short.Signature = base64.StdEncoding.EncodeToString([]byte("too-short"))
	if err := verifyRegistryEntrySignature(short); err == nil {
		t.Fatal("签名长度不对应拒绝安装")
	}

	// 三元组任一字段被篡改都必须失败——这正是「清单被劫持」的场景。
	for name, mutate := range map[string]func(*moduleRegistryEntry){
		"篡改摘要": func(e *moduleRegistryEntry) { e.MainSha256 = "0000000000000000" },
		"篡改版本": func(e *moduleRegistryEntry) { e.Version = "9.9.9" },
		"篡改标识": func(e *moduleRegistryEntry) { e.ID = "evil" },
	} {
		tampered := entry
		mutate(&tampered)
		if err := verifyRegistryEntrySignature(tampered); err == nil {
			t.Fatalf("%s 后签名仍通过，验签无效", name)
		}
	}

	// 换一个公钥：签名对不上。
	otherPub, _, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	nativeModuleUpdatePubKey = base64.StdEncoding.EncodeToString(otherPub)
	if err := verifyRegistryEntrySignature(entry); err == nil {
		t.Fatal("公钥不匹配应拒绝安装")
	}

	// 公钥本身非法：不能退化成放行。
	nativeModuleUpdatePubKey = "not-a-key"
	if err := verifyRegistryEntrySignature(entry); err == nil {
		t.Fatal("公钥非法应拒绝安装，不能放行")
	}
}
