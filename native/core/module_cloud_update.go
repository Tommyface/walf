package core

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// 模块云更新：在既有 registry 安装链路上叠加「检查更新 + 签名校验 + 原子热替换」。
//
// 安全边界：
//   - 更新地址与公钥都是编译期 -ldflags -X 注入；两者任一为空则整条链路关闭，
//     本地构建与 fork 默认不会连到任何更新服务，也不会信任任何签名。
//   - 签名覆盖 id|version|mainSha256 三元组，发布方用 Ed25519 私钥签发。
//     只校验摘要本身不够——攻击者若能改清单，也能把 mainSha256 换成自己的。
//   - 清单与包仍走 InstallFromRegistry 的 HTTPS + sha256 双闸；云更新只是
//     在它前面加一层「远端身份可信」与「版本确实更新」的判断。

var (
	// nativeModuleUpdateURL 是更新清单地址，编译期注入。空表示关闭云更新。
	nativeModuleUpdateURL = ""
	// nativeModuleUpdatePubKey 是 Ed25519 公钥（标准 base64，32 字节），编译期注入。
	nativeModuleUpdatePubKey = ""
)

// cloudUpdateEnabled 判断是否配置了完整的云更新参数。
func cloudUpdateEnabled() bool {
	return strings.TrimSpace(nativeModuleUpdateURL) != "" && strings.TrimSpace(nativeModuleUpdatePubKey) != ""
}

// registrySignatureRequired 判断注册表安装是否强制验签。
//
// 只看公钥、不看更新地址：注册表安装是用户自己填清单地址，与云更新是否启用无关。
// 公钥为空时保持旧清单兼容——存量清单没有 signature 字段，强制验签会让它们全部装不上。
func registrySignatureRequired() bool {
	return strings.TrimSpace(nativeModuleUpdatePubKey) != ""
}

// verifyRegistryEntrySignature 校验清单条目的发布方签名。
//
// 为什么需要：清单与模块包都走 HTTPS + sha256，但 sha256 写在同一份清单里。
// 清单被劫持时，攻击者可以把 mainSha256 换成自己那份代码的摘要，两道闸一起失效。
// 签名覆盖 id|version|mainSha256，私钥不在攻击者手里，篡改清单就装不上。
//
// 与云更新的 verifyUpdateSignature 共用同一套载荷与公钥，发布方只需签一次。
func verifyRegistryEntrySignature(entry moduleRegistryEntry) error {
	if !registrySignatureRequired() {
		return nil
	}
	pub, err := decodeUpdatePublicKey(nativeModuleUpdatePubKey)
	if err != nil {
		return err
	}
	signatureText := strings.TrimSpace(entry.Signature)
	if signatureText == "" {
		return fmt.Errorf("模块 %s 缺少发布方签名，已拒绝安装", entry.ID)
	}
	signature, err := base64.StdEncoding.DecodeString(signatureText)
	if err != nil || len(signature) != ed25519.SignatureSize {
		return fmt.Errorf("模块 %s 的签名格式无效，已拒绝安装", entry.ID)
	}
	payload := moduleSignaturePayload(entry.ID, entry.Version, entry.MainSha256)
	if !ed25519.Verify(pub, []byte(payload), signature) {
		return fmt.Errorf("模块 %s 的签名校验失败，清单可能被篡改，已拒绝安装", entry.ID)
	}
	return nil
}

// moduleUpdateCandidate 是一条待更新建议，签名随候选一起返回，
// 由 apply 阶段在真正下载安装前校验，避免把校验时机提前到只拿清单的 check 阶段。
type moduleUpdateCandidate struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Version     string `json:"version"`
	Installed   string `json:"installed"`
	MainSha256  string `json:"mainSha256"`
	Signature   string `json:"signature"`
	RegistryURL string `json:"registryUrl"`
	// API / APIs 随候选一起返回，让诊断能看到这次更新将落在哪个槽位。
	API  int   `json:"api"`
	APIs []int `json:"apis,omitempty"`
}

// checkModuleUpdates 拉取远端清单，返回所有「已安装且有更新版本」的模块。
// 未安装、版本退步、不可安装（retired/blocked）的条目一律不返回。
func (engine *nativeEngine) checkModuleUpdates() ([]moduleUpdateCandidate, error) {
	if !cloudUpdateEnabled() {
		return []moduleUpdateCandidate{}, nil
	}
	raw, err := downloadRegistry(nativeModuleUpdateURL, registryMaxBytes)
	if err != nil {
		return nil, fmt.Errorf("更新清单无法下载：%w", err)
	}
	list, err := ParseModuleRegistry(raw)
	if err != nil {
		return nil, err
	}
	installed := map[string]string{}
	for _, manifest := range ModuleManifests() {
		installed[strings.ToLower(strings.TrimSpace(manifest.ID))] = strings.TrimSpace(manifest.Version)
	}

	removed := loadRemovedModules(engine.directory)
	var out []moduleUpdateCandidate
	for _, entry := range list.EntriesFiltered(true) {
		id := strings.ToLower(strings.TrimSpace(entry.ID))
		current, ok := installed[id]
		if !ok {
			continue // 未安装的模块：云更新不负责自动安装新源
		}
		if removed[id] {
			continue // 用户主动卸载过的不再装回
		}
		if compareModuleVersion(entry.Version, current) <= 0 {
			continue
		}
		selectedAPI := 0
		slots := moduleRegistryEntryAPIs(entry)
		if len(slots) > 0 {
			var err error
			selectedAPI, err = selectAPISlot(slots)
			if err != nil {
				continue // 槽位都不支持：不给用户推一个注定装不上的更新
			}
			if err := checkModuleAPI(moduleManifest{MinAPI: entry.MinAPI, API: selectedAPI}); err != nil {
				continue
			}
		}
		out = append(out, moduleUpdateCandidate{
			ID:          id,
			Name:        entry.Name,
			Version:     strings.TrimSpace(entry.Version),
			Installed:   current,
			MainSha256:  entry.MainSha256,
			Signature:   entry.Signature,
			RegistryURL: nativeModuleUpdateURL,
			API:         selectedAPI,
			APIs:        slots,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out, nil
}

// applyModuleUpdate 校验候选签名后覆盖安装。签名不过直接拒绝，不触碰模块目录。
func (engine *nativeEngine) applyModuleUpdate(candidate moduleUpdateCandidate) (moduleStatus, error) {
	if !cloudUpdateEnabled() {
		return moduleStatus{}, errors.New("当前构建未启用模块云更新")
	}
	if err := verifyUpdateSignature(candidate); err != nil {
		return moduleStatus{}, err
	}
	status, err := engine.InstallFromRegistry(registryInstallRequest{
		RegistryURL:  candidate.RegistryURL,
		ModuleID:     candidate.ID,
		IncludeAdult: true, // 只更新已安装模块，其成人可见性已在安装时决定
		Force:        true, // 云更新是就地覆盖：新版本目录与旧版本并存，激活指针指向最新
	})
	if err != nil {
		return moduleStatus{}, err
	}
	return status, nil
}

// verifyUpdateSignature 用编译期公钥验证候选三元组签名。
func verifyUpdateSignature(candidate moduleUpdateCandidate) error {
	pub, err := decodeUpdatePublicKey(nativeModuleUpdatePubKey)
	if err != nil {
		return err
	}
	signature, err := base64.StdEncoding.DecodeString(strings.TrimSpace(candidate.Signature))
	if err != nil || len(signature) != ed25519.SignatureSize {
		return errors.New("模块更新签名格式无效")
	}
	payload := moduleSignaturePayload(candidate.ID, candidate.Version, candidate.MainSha256)
	if !ed25519.Verify(pub, []byte(payload), signature) {
		return fmt.Errorf("模块 %s 更新签名校验失败，已拒绝", candidate.ID)
	}
	return nil
}

// moduleSignaturePayload 是签名覆盖的规范串，发布端必须用同一格式签发。
func moduleSignaturePayload(id, version, mainSha256 string) string {
	return strings.ToLower(strings.TrimSpace(id)) + "|" +
		strings.TrimSpace(version) + "|" +
		strings.ToLower(strings.TrimSpace(mainSha256))
}

func decodeUpdatePublicKey(encoded string) (ed25519.PublicKey, error) {
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(encoded))
	if err != nil || len(raw) != ed25519.PublicKeySize {
		return nil, errors.New("模块更新公钥无效")
	}
	return ed25519.PublicKey(raw), nil
}

// compareModuleVersion 比较点分数字版本：a>b 返回正数，a<b 返回负数，相等返回 0。
// 无法解析的段按 0 处理；位数不同的按缺段为 0 对齐（1.2 == 1.2.0）。
// `.` 与 `+` 都作分隔符，让 1.7.14+93 的构建号 93 也参与比较；
// `-` 预发布后缀（如 1.2.3-beta）截断，避免 alpha/beta 被算成数字。
func compareModuleVersion(a, b string) int {
	parse := func(v string) []int {
		v = strings.TrimSpace(v)
		if index := strings.IndexByte(v, '-'); index >= 0 {
			v = v[:index]
		}
		parts := strings.FieldsFunc(v, func(r rune) bool { return r == '.' || r == '+' })
		out := make([]int, 0, len(parts))
		for _, part := range parts {
			n, err := strconv.Atoi(strings.TrimSpace(part))
			if err != nil || n < 0 {
				n = 0
			}
			out = append(out, n)
		}
		return out
	}
	left, right := parse(a), parse(b)
	length := len(left)
	if len(right) > length {
		length = len(right)
	}
	for i := 0; i < length; i++ {
		var l, r int
		if i < len(left) {
			l = left[i]
		}
		if i < len(right) {
			r = right[i]
		}
		if l != r {
			return l - r
		}
	}
	return 0
}

// moduleRemovedFileName 记录用户主动卸载过的模块：云更新不得把这些源装回。
const moduleRemovedFileName = ".cloud-update-removed.json"

func moduleRemovedFile(dataDir string) string {
	return filepath.Join(moduleRoot(dataDir), moduleRemovedFileName)
}

// loadRemovedModules 读取用户主动卸载过的模块清单。
// 卸载时写入、重新安装时移除；云更新必须尊重它，否则用户卸载的源会被后台偷偷装回。
func loadRemovedModules(dataDir string) map[string]bool {
	out := map[string]bool{}
	data, err := os.ReadFile(moduleRemovedFile(dataDir))
	if err != nil {
		return out
	}
	var ids []string
	if json.Unmarshal(data, &ids) != nil {
		return out
	}
	for _, id := range ids {
		out[strings.ToLower(strings.TrimSpace(id))] = true
	}
	return out
}

// markModuleRemoved 记录一个模块被用户主动卸载；幂等。
func markModuleRemoved(dataDir, id string) error {
	id = strings.ToLower(strings.TrimSpace(id))
	removed := loadRemovedModules(dataDir)
	removed[id] = true
	return writeRemovedModules(dataDir, removed)
}

// unmarkModuleRemoved 在用户重新安装模块时清除卸载标记。
func unmarkModuleRemoved(dataDir, id string) error {
	id = strings.ToLower(strings.TrimSpace(id))
	removed := loadRemovedModules(dataDir)
	if !removed[id] {
		return nil
	}
	delete(removed, id)
	return writeRemovedModules(dataDir, removed)
}

func writeRemovedModules(dataDir string, removed map[string]bool) error {
	ids := make([]string, 0, len(removed))
	for id, flag := range removed {
		if flag {
			ids = append(ids, id)
		}
	}
	sort.Strings(ids)
	if err := os.MkdirAll(moduleRoot(dataDir), 0o700); err != nil {
		return err
	}
	data, err := json.Marshal(ids)
	if err != nil {
		return err
	}
	return os.WriteFile(moduleRemovedFile(dataDir), data, 0o600)
}
