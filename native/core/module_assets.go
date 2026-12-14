package core

import (
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
)

// 模块内嵌媒体：让示例/离线模块可以自带播放资源，不依赖任何外部服务。
//
// 为什么需要它：
// 播放地址强制 http(s)（isProviderHTTPMediaURL），模块又没有任何读文件能力，
// 所以「随模块打包一份 HLS」在旧宿主下根本走不通——模块读不到自己目录里的文件，
// 打包白名单（pack_modules.py）也不收媒体文件。
//
// 安全边界（三道闸，缺一不可）：
//  1. manifest.assets 白名单：模块只能读自己显式声明的文件，读不到目录里的其他东西；
//  2. 路径规范化：拒绝绝对路径、`..` 穿越与符号链接逃逸，解析结果必须仍在模块目录内；
//  3. 扩展名 + 单文件大小白名单：只收媒体类型，且不超过 moduleAssetMaxBytes。
//
// 未声明 assets 的模块不受影响：resolveMedia 不返回 asset 字段，行为与旧版完全一致。

const (
	// moduleAssetMaxBytes 是单个内嵌媒体文件的大小上限。
	//
	// 与 moduleEntryBytes（安装器解压上限）和 pack_modules.py 的 MAX_FILE_BYTES
	// 保持一致：超出这个大小的文件根本进不了模块包，宿主给更大的额度没有意义，
	// 只会让「手动放进目录的模块」与「装 zip 的模块」行为不一致。
	moduleAssetMaxBytes = moduleEntryBytes
	// moduleAssetMaxCount 是单个模块可声明的资产数量上限。
	moduleAssetMaxCount = 256
)

// moduleAssetExtensions 是允许内嵌的媒体扩展名。
// 与 app_stream.go 的 nativeAsset 扩展名推断保持一致，避免注册出播放器不认的类型。
var moduleAssetExtensions = map[string]bool{
	".m3u8":   true,
	".ts":     true,
	".m4s":    true,
	".mp4":    true,
	".aac":    true,
	".m4a":    true,
	".mp3":    true,
	".key":    true,
	".vtt":    true,
	".webvtt": true,
}

// moduleAssetContentType 按扩展名给出 Content-Type；未知扩展名返回空串。
func moduleAssetContentType(name string) string {
	switch strings.ToLower(path.Ext(name)) {
	case ".m3u8":
		return "application/vnd.apple.mpegurl"
	case ".ts":
		return "video/mp2t"
	case ".m4s", ".mp4":
		return "video/mp4"
	case ".aac", ".m4a":
		return "audio/mp4"
	case ".mp3":
		return "audio/mpeg"
	case ".key":
		return "application/octet-stream"
	case ".vtt", ".webvtt":
		return "text/vtt"
	}
	return ""
}

// normalizeModuleAssetPath 校验并规范化模块内的资产相对路径。
// 返回的路径用正斜杠表示，可直接用于白名单比对。
func normalizeModuleAssetPath(raw string) (string, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return "", errors.New("资产路径为空")
	}
	if strings.ContainsRune(trimmed, '\\') {
		return "", errors.New("资产路径不能包含反斜杠")
	}
	if strings.HasPrefix(trimmed, "/") || filepath.IsAbs(trimmed) {
		return "", errors.New("资产路径必须是相对路径")
	}
	// 用 path.Clean 而非 filepath.Clean：资产路径在 manifest 与 JS 里都是 URL 语义。
	cleaned := path.Clean(trimmed)
	if cleaned == "." || cleaned == ".." || strings.HasPrefix(cleaned, "../") {
		return "", errors.New("资产路径不能跳出模块目录")
	}
	if !moduleAssetExtensions[strings.ToLower(path.Ext(cleaned))] {
		return "", fmt.Errorf("不支持的资产类型：%s", path.Ext(cleaned))
	}
	return cleaned, nil
}

// moduleAssetAllowed 判断规范化后的路径是否在 manifest.assets 白名单内。
func moduleAssetAllowed(manifest moduleManifest, cleaned string) bool {
	for _, declared := range manifest.Assets {
		normalized, err := normalizeModuleAssetPath(declared)
		if err != nil {
			continue
		}
		if normalized == cleaned {
			return true
		}
	}
	return false
}

// resolveModuleAsset 校验模块声明的资产路径并返回磁盘上的绝对路径。
//
// root 是模块当前生效版本的目录（jsModule.dir）。即使白名单被绕过，
// 这里的目录逃逸检查也会再挡一次——两道闸独立生效。
func resolveModuleAsset(root, raw string, manifest moduleManifest) (string, string, error) {
	if strings.TrimSpace(root) == "" {
		return "", "", errors.New("当前模块目录不可用")
	}
	cleaned, err := normalizeModuleAssetPath(raw)
	if err != nil {
		return "", "", err
	}
	if !moduleAssetAllowed(manifest, cleaned) {
		return "", "", fmt.Errorf("资产 %s 未在 manifest.assets 中声明", cleaned)
	}
	absolute := filepath.Join(root, filepath.FromSlash(cleaned))
	// 目录逃逸检查：解析后的路径必须仍在 root 之内。
	relative, err := filepath.Rel(root, absolute)
	if err != nil || relative == ".." || strings.HasPrefix(relative, ".."+string(filepath.Separator)) {
		return "", "", errors.New("资产路径不能跳出模块目录")
	}
	info, err := os.Lstat(absolute)
	if err != nil {
		return "", "", errors.New("资产文件不存在")
	}
	if !info.Mode().IsRegular() {
		// 符号链接、目录、设备文件一律拒绝：zip 解压不会产生这些，
		// 出现了就说明目录被外部改动过。
		return "", "", errors.New("资产不是普通文件")
	}
	if info.Size() > moduleAssetMaxBytes {
		return "", "", fmt.Errorf("资产超过 %d MB 上限", moduleAssetMaxBytes>>20)
	}
	return absolute, cleaned, nil
}

// readModuleAsset 读取一个已校验的资产文件。
func readModuleAsset(absolute string) ([]byte, error) {
	data, err := os.ReadFile(absolute)
	if err != nil {
		return nil, errors.New("资产读取失败")
	}
	if len(data) > moduleAssetMaxBytes {
		return nil, fmt.Errorf("资产超过 %d MB 上限", moduleAssetMaxBytes>>20)
	}
	return data, nil
}

// validateModuleAssets 校验 manifest.assets 声明本身（加载期调用）。
// 声明非法不拒绝整个模块——那会让存量模块因多写一个字段而装不上；
// 只在 warnings 里记一条，运行期该资产一律不可用。
func validateModuleAssets(manifest moduleManifest) []string {
	if len(manifest.Assets) == 0 {
		return nil
	}
	warnings := make([]string, 0, 2)
	if len(manifest.Assets) > moduleAssetMaxCount {
		warnings = append(warnings, fmt.Sprintf("模块声明了 %d 个资产，超过上限 %d，已全部忽略", len(manifest.Assets), moduleAssetMaxCount))
		return warnings
	}
	seen := map[string]bool{}
	invalid := 0
	for _, declared := range manifest.Assets {
		cleaned, err := normalizeModuleAssetPath(declared)
		if err != nil || seen[cleaned] {
			invalid++
			continue
		}
		seen[cleaned] = true
	}
	if invalid > 0 {
		warnings = append(warnings, fmt.Sprintf("模块有 %d 个资产声明不合法或重复，已忽略", invalid))
	}
	return warnings
}
