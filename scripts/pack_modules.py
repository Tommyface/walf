#!/usr/bin/env python3
"""把 modules/<id>/ 打成 dist/<id>-<version>.zip，供 registry 的 zip 字段指向。

包的内部结构固定为 `manifest.json` + `main.js` 两个文件平铺在 zip 根，
与 `module_loader.go` 的解析顺序一致（先读 manifest，再读 main）。

用法：
  python3 scripts/pack_modules.py ../modules --out ../push-tomguo-modules/dist
  python3 scripts/pack_modules.py ../modules --out ... --missing   # 只补 registry 里缺的
退出码：0 = 全部就位；1 = 有模块缺文件或 manifest 不合法。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import sys
import zipfile

REQUIRED = ('manifest.json', 'main.js')


def _same_content(module_dir: pathlib.Path, archive_path: pathlib.Path) -> bool:
    """zip 内的 main.js 与磁盘一致才算最新。"""
    try:
        with zipfile.ZipFile(archive_path) as archive:
            if set(archive.namelist()) != set(REQUIRED):
                return False
            inner = hashlib.sha256(archive.read('main.js')).hexdigest()
    except (zipfile.BadZipFile, KeyError):
        return False
    disk = hashlib.sha256((module_dir / 'main.js').read_bytes()).hexdigest()
    return inner == disk


def pack(module_dir: pathlib.Path, out_dir: pathlib.Path) -> tuple[str, bool]:
    missing = [name for name in REQUIRED if not (module_dir / name).exists()]
    if missing:
        return f'{module_dir.name}: 缺 {missing}', False
    manifest = json.loads((module_dir / 'manifest.json').read_text(encoding='utf-8'))
    for key in ('id', 'name', 'version', 'runtime', 'api'):
        if key not in manifest:
            return f'{module_dir.name}: manifest 缺 {key}', False
    target = out_dir / f"{manifest['id']}-{manifest['version']}.zip"
    # 同内容不重打：直接比 main.js 的 sha256，比 mtime 可靠——
    # mtime 会因 checkout / rsync 变动，内容不会。
    if target.exists() and _same_content(module_dir, target):
        return f'{target.name}: 已最新', True
    with zipfile.ZipFile(target, 'w', zipfile.ZIP_DEFLATED) as archive:
        for name in REQUIRED:
            archive.write(module_dir / name, arcname=name)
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
