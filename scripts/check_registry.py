#!/usr/bin/env python3
"""注册表与模块目录、zip 包的三方一致性校验。

三方指：`modules/<id>/` 磁盘文件、`dist/<id>-<version>.zip` 包内文件、
`registry/*.json` 的 `mainSha256`。任一方不一致都说明发布链路断了：
- 磁盘 ≠ registry：`fill_module_digest.py` 没跑，或改了 main.js 没回填；
- zip ≠ 磁盘：包是旧的，用户装到的是上一版逻辑；
- zip ≠ registry：包的版本号与清单对不上，下载链接指向错误内容。

同时校验：目录里每个模块都在 registry 里（漏登记会让用户看不到）；
registry 里每条都有对应 zip（死链）；`adult` 标记两边一致。

用法：python3 scripts/check_registry.py [--modules ../modules] [--dist ../push-tomguo-modules/dist]
退出码：0 = 三方一致；1 = 有偏差。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import sys
import zipfile

REGISTRIES = ('registry-all.json', 'registry.json', 'registry-adult.json')
PACK_FILES = ('manifest.json', 'main.js')

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import registry_health  # noqa: E402


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def load_registry(root: pathlib.Path) -> dict[str, dict]:
    merged: dict[str, dict] = {}
    for name in REGISTRIES:
        path = root / name
        if not path.exists():
            continue
        for entry in json.loads(path.read_text(encoding='utf-8')).get('plugins', []):
            merged.setdefault(entry['id'], entry)
    return merged


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--modules', default='../modules')
    parser.add_argument('--dist', default='../push-tomguo-modules/dist')
    parser.add_argument('--registry', default='registry')
    parser.add_argument(
        '--strict', action='store_true',
        help='模块/dist 目录不存在时视为失败（CI 有私有仓库时用）；默认优雅跳过',
    )
    options = parser.parse_args()

    module_root = pathlib.Path(options.modules)
    dist_root = pathlib.Path(options.dist)
    entries = load_registry(pathlib.Path(options.registry))
    # G4：私有模块仓库（../modules、../push-tomguo-modules/dist）不在本仓库内，
    # 沙箱/开源检出里必然缺失。缺目录不是"三方不一致"，而是"无数据可校验"：
    # 默认打印提示并以 0 退出；--strict 下才失败。避免脚本以 traceback 崩溃。
    missing = [p for p in (module_root, dist_root) if not p.is_dir()]
    if missing:
        hint = '、'.join(str(p) for p in missing)
        if options.strict:
            print(f'错误（--strict）：缺少模块目录：{hint}')
            return 1
        print(f'跳过：缺少模块目录 {hint}（私有仓库未检出）；'
              f'用 --modules/--dist 指定路径，或 --strict 要求必须存在。')
        return 0
    modules = {
        path.name: path for path in module_root.iterdir() if path.is_dir()
    }

    problems: list[str] = []

    for module_id in sorted(set(modules) - set(entries)):
        problems.append(f'{module_id}: 模块目录有，registry 缺（用户看不到）')
    for module_id in sorted(set(entries) - set(modules)):
        problems.append(f'{module_id}: registry 有，模块目录缺（死链）')

    for module_id in sorted(set(modules) & set(entries)):
        entry = entries[module_id]
        directory = modules[module_id]
        manifest_path = directory / 'manifest.json'
        main_path = directory / 'main.js'
        if not manifest_path.exists() or not main_path.exists():
            problems.append(f'{module_id}: 缺 manifest.json 或 main.js')
            continue
        manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
        disk = sha256(main_path.read_bytes())

        if manifest.get('adult') != entry.get('adult'):
            problems.append(
                f'{module_id}: adult 不一致（manifest {manifest.get("adult")} / '
                f'registry {entry.get("adult")}）'
            )
        if disk != entry.get('mainSha256'):
            problems.append(f'{module_id}: 磁盘 main.js 与 registry digest 不一致')
        if manifest.get('version') != entry.get('version'):
            problems.append(
                f'{module_id}: 版本不一致（manifest {manifest.get("version")} / '
                f'registry {entry.get("version")}）'
            )
        if 'health' in entry:
            problems.extend(registry_health.check_entry(module_id, entry['health']))
        else:
            problems.append(f'{module_id}: 缺 health 块（schema2 必填）')

        archive = dist_root / f"{entry['id']}-{entry['version']}.zip"
        if not archive.exists():
            problems.append(f'{module_id}: zip 缺（{archive.name}）')
            continue
        try:
            with zipfile.ZipFile(archive) as opened:
                if set(opened.namelist()) != set(PACK_FILES):
                    problems.append(
                        f'{module_id}: zip 内结构异常 {sorted(opened.namelist())}'
                    )
                    continue
                packed = sha256(opened.read('main.js'))
        except zipfile.BadZipFile:
            problems.append(f'{module_id}: zip 损坏')
            continue
        if packed != disk:
            problems.append(f'{module_id}: zip 内 main.js 与磁盘不一致（包是旧的）')
        if packed != entry.get('mainSha256'):
            problems.append(f'{module_id}: zip 内 main.js 与 registry digest 不一致')

    print(f'模块目录 {len(modules)} 个 / registry {len(entries)} 条 / zip 目录 {dist_root}')
    if problems:
        print(f'\n问题 {len(problems)} 处：')
        for item in problems:
            print(f'  {item}')
        return 1
    print('\n三方一致：通过')
    return 0


if __name__ == '__main__':
    sys.exit(main())
