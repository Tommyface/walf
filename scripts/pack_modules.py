#!/usr/bin/env python3
"""把 modules/<id>/ 打成 dist/<id>-<version>.zip，供 registry 的 zip 字段指向。

包内结构：
- 必需 manifest.json + main.js（与 module_loader.go 的解析顺序一致：先读 manifest，再读 main）；
- 可选 rules.json（O1 选择器外置，host.selectRule 运行时按规则名读它）；
- 可选 manifest.assets 声明的内嵌媒体（离线模块用，路径与模块目录内一致）。

只打白名单文件，不扫整个目录：README、测试、临时文件不该进包。
内嵌媒体按 manifest.assets 逐条登记，路径必须相对且不能跳出模块目录——
与宿主 module_assets.go 的三道闸保持一致，避免打出装上却读不到的包。
单文件上限与安装器一致，避免打出装不上的包。

用法：
  python3 scripts/pack_modules.py ../modules --out ../push-tomguo-modules/dist
  python3 scripts/pack_modules.py ../modules --out ... --missing   # 只补 registry 里缺的
退出码：0 = 全部就位；1 = 有模块缺文件、文件超限或 manifest 不合法。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import sys
import zipfile

REQUIRED = ('manifest.json', 'main.js')
# 可选资源走白名单：加新资源文件时在这里显式登记，别改成 glob 扫目录。
OPTIONAL = ('rules.json',)
PAYLOAD = REQUIRED + OPTIONAL
MAX_FILE_BYTES = 4 * 1024 * 1024
# 与 native/core/module_assets.go 的 moduleAssetExtensions 保持一致。
ASSET_EXTENSIONS = {
    '.m3u8', '.ts', '.m4s', '.mp4', '.aac', '.m4a', '.mp3', '.key', '.vtt', '.webvtt',
}


def declared_assets(manifest: dict) -> list[str]:
    """manifest.assets 声明的内嵌媒体路径；非法声明直接报错，不静默丢弃。"""
    raw = manifest.get('assets') or []
    if not isinstance(raw, list):
        raise ValueError('assets 必须是字符串数组')
    out = []
    for item in raw:
        if not isinstance(item, str):
            raise ValueError(f'assets 条目必须是字符串：{item!r}')
        if item.startswith('/') or '\\' in item or '..' in item.split('/'):
            raise ValueError(f'资产路径不能是绝对路径或跳出模块目录：{item}')
        if pathlib.PurePosixPath(item).suffix.lower() not in ASSET_EXTENSIONS:
            raise ValueError(f'不支持的资产类型：{item}')
        out.append(item)
    return out


def disk_payload(module_dir: pathlib.Path) -> dict[str, pathlib.Path]:
    """实际存在的打包文件：必需项 + 可选项 + manifest.assets 声明的媒体。"""
    payload = {
        name: module_dir / name
        for name in PAYLOAD
        if (module_dir / name).is_file()
    }
    manifest_path = module_dir / 'manifest.json'
    if manifest_path.is_file():
        manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
        for asset in declared_assets(manifest):
            path = module_dir / asset
            if path.is_file():
                payload[asset] = path
    return payload


def _same_content(module_dir: pathlib.Path, archive_path: pathlib.Path) -> bool:
    """zip 内容与磁盘逐个文件一致才算最新。"""
    disk = disk_payload(module_dir)
    try:
        with zipfile.ZipFile(archive_path) as archive:
            if set(archive.namelist()) != set(disk):
                return False
            return all(
                hashlib.sha256(archive.read(name)).hexdigest()
                == hashlib.sha256(path.read_bytes()).hexdigest()
                for name, path in disk.items()
            )
    except (zipfile.BadZipFile, KeyError):
        return False


def pack(module_dir: pathlib.Path, out_dir: pathlib.Path) -> tuple[str, bool]:
    missing = [name for name in REQUIRED if not (module_dir / name).is_file()]
    if missing:
        return f'{module_dir.name}: 缺 {missing}', False
    manifest = json.loads((module_dir / 'manifest.json').read_text(encoding='utf-8'))
    for key in ('id', 'name', 'version', 'runtime', 'api'):
        if key not in manifest:
            return f'{module_dir.name}: manifest 缺 {key}', False
    try:
        assets = declared_assets(manifest)
    except ValueError as error:
        return f'{module_dir.name}: {error}', False
    # 声明了却缺文件：打出装上读不到的包，比直接失败更难排查。
    absent = [name for name in assets if not (module_dir / name).is_file()]
    if absent:
        return f'{module_dir.name}: manifest.assets 声明的文件不存在: {absent}', False
    payload = disk_payload(module_dir)
    oversized = [
        name for name, path in payload.items()
        if path.stat().st_size > MAX_FILE_BYTES
    ]
    if oversized:
        return f'{module_dir.name}: 文件超过 4MB: {oversized}', False
    target = out_dir / f"{manifest['id']}-{manifest['version']}.zip"
    # 同内容不重打：逐个比 sha256，比 mtime 可靠——
    # mtime 会因 checkout / rsync 变动，内容不会。
    if target.exists() and _same_content(module_dir, target):
        return f'{target.name}: 已最新', True
    with zipfile.ZipFile(target, 'w', zipfile.ZIP_DEFLATED) as archive:
        for name, path in sorted(payload.items()):
            archive.write(path, arcname=name)
    return f'{target.name}: 打包 {target.stat().st_size} 字节', True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('modules', help='模块根目录')
    parser.add_argument('--out', required=True, help='zip 输出目录')
    parser.add_argument('--missing', action='store_true', help='只处理缺失的包')
    options = parser.parse_args()

    root = pathlib.Path(options.modules)
    out_dir = pathlib.Path(options.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    if not root.is_dir():
        print(f'模块目录不存在：{root}')
        return 1

    failures = 0
    packed = 0
    for module_dir in sorted(p for p in root.iterdir() if p.is_dir()):
        if not (module_dir / 'manifest.json').exists():
            continue
        if options.missing:
            manifest = json.loads(
                (module_dir / 'manifest.json').read_text(encoding='utf-8')
            )
            target = out_dir / f"{manifest['id']}-{manifest['version']}.zip"
            if target.exists():
                continue
        message, ok = pack(module_dir, out_dir)
        print(message)
        packed += 1
        if not ok:
            failures += 1
    print(f'\n处理 {packed} 个，失败 {failures} 个')
    return 0 if failures == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
