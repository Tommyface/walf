#!/usr/bin/env python3
"""注册表与模块目录、zip 包的三方一致性校验。

三方指：`modules/<id>/` 磁盘文件、`dist/<id>-<version>.zip` 包内文件、
`registry/*.json` 的 `mainSha256`。任一方不一致都说明发布链路断了：
- 磁盘 ≠ registry：`fill_module_digest.py` 没跑，或改了 main.js 没回填；
- zip ≠ 磁盘：包是旧的，用户装到的是上一版逻辑；
- zip ≠ registry：包的版本号与清单对不上，下载链接指向错误内容。

同时校验：目录里每个模块都在 registry 里（漏登记会让用户看不到）；
registry 里每条都有对应 zip（死链）；`adult` 标记两边一致。

用法：python3 scripts/check_registry.py [--modules DIR] [--dist DIR] [--registry DIR]
      [--allow-missing]
退出码：0 = 三方一致；1 = 有偏差或缺少必需目录。

目录解析顺序（与 test/modules/modules_root.mjs 一致）：
  1. 命令行 --modules/--dist；2. 环境变量 WEFT_MODULES_DIR / WEFT_MODULES_DIST；
  3. 仓库内 modules/ 与 dist/。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import pathlib
import sys
import zipfile

REGISTRIES = ('registry-all.json', 'registry.json', 'registry-adult.json')
PACK_FILES = ('manifest.json', 'main.js')

REPO = pathlib.Path(__file__).resolve().parent.parent

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import registry_health  # noqa: E402
from module_api_slots import parse_api_slots  # noqa: E402


def default_modules_root() -> pathlib.Path:
    """模块根目录：环境变量 → 仓库内 → 仓库外并列双仓库 → 回落仓库内。"""
    override = os.environ.get('WEFT_MODULES_DIR')
    if override:
        return pathlib.Path(override).resolve()
    in_repo = REPO / 'modules'
    if in_repo.is_dir():
        return in_repo
    sibling = REPO.parent / 'modules'
    if sibling.is_dir():
        return sibling
    return in_repo


def default_dist_root() -> pathlib.Path:
    override = os.environ.get('WEFT_MODULES_DIST')
    if override:
        return pathlib.Path(override).resolve()
    in_repo = REPO / 'dist'
    if in_repo.is_dir():
        return in_repo
    sibling = REPO.parent / 'push-tomguo-modules' / 'dist'
    if sibling.is_dir():
        return sibling
    return in_repo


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
    parser.add_argument('--modules', default=None, help='模块根目录（默认自动解析）')
    parser.add_argument('--dist', default=None, help='zip 产物目录（默认自动解析）')
    parser.add_argument('--registry', default=None, help='registry 目录（默认自动解析）')
    parser.add_argument(
        '--allow-missing', action='store_true',
        help='模块/registry 目录缺失时显式跳过并以 0 退出'
             '（开源检出、私有仓库未就位时用）',
    )
    parser.add_argument(
        '--strict', action='store_true',
        help='已废弃：缺目录默认即失败，此开关仅为兼容旧调用保留',
    )
    options = parser.parse_args()

    module_root = pathlib.Path(options.modules) if options.modules else default_modules_root()
    dist_root = pathlib.Path(options.dist) if options.dist else default_dist_root()
    registry_root = (
        pathlib.Path(options.registry) if options.registry
        else (REPO / 'registry' if (REPO / 'registry').is_dir()
              else REPO.parent / 'push-tomguo-modules' / 'registry')
    )
    entries = load_registry(registry_root)

    # G4（原设计）：私有模块仓库不在本仓库内时，缺目录不是"三方不一致"，
    # 而是"无数据可校验"。但"无数据可校验"绝不能与"校验通过"同为退出码 0——
    # 那会让门禁在什么都没验的情况下显示绿灯。
    # 现在的约定：缺模块/registry 目录默认失败；确实要跳过必须显式 --allow-missing，
    # 且打印可被 grep 的"跳过"字样。zip 产物缺失则只跳过 zip 校验，
    # 磁盘 ↔ registry 仍照常校验。
    missing = [p for p in (module_root, registry_root) if not p.is_dir()]
    if missing:
        hint = '、'.join(str(p) for p in missing)
        if options.allow_missing:
            print(f'跳过：缺少目录 {hint}（--allow-missing）；本次未做任何校验。')
            return 0
        print(f'错误：缺少目录 {hint}。')
        print('  用 --modules/--registry 指定路径，或设 WEFT_MODULES_DIR；')
        print('  确属私有仓库未检出时加 --allow-missing 显式跳过。')
        return 1
    modules = {
        path.name: path for path in module_root.iterdir() if path.is_dir()
    }
    has_dist = dist_root.is_dir()
    if not has_dist:
        print(f'提示：zip 产物目录不存在（{dist_root}），本次跳过 zip 校验；'
              f'磁盘 ↔ registry 仍照常校验。')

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
        try:
            manifest_apis = parse_api_slots(manifest)
            entry_apis = parse_api_slots(entry)
        except ValueError as error:
            problems.append(f'{module_id}: api 槽位声明无效（{error}）')
        else:
            if manifest_apis != entry_apis:
                problems.append(
                    f'{module_id}: api 槽位不一致（manifest {manifest_apis} / '
                    f'registry {entry_apis}）'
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

        if not has_dist:
            continue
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

    zip_state = dist_root if has_dist else f'{dist_root}（缺失，已跳过 zip 校验）'
    print(f'模块目录 {len(modules)} 个 / registry {len(entries)} 条 / zip 目录 {zip_state}')
    if problems:
        print(f'\n问题 {len(problems)} 处：')
        for item in problems:
            print(f'  {item}')
        return 1
    print('\n三方一致：通过' if has_dist else '\n磁盘 ↔ registry 一致：通过（zip 未校验）')
    return 0


if __name__ == '__main__':
    sys.exit(main())
