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
