#!/usr/bin/env python3
"""盘点主程序里还剩哪些内置源实现，以及它们的耦合面。

S7 的目标是「主程序含源实现 0 行」。判据不是「provider_*.go 文件数为 0」——
那些文件里大半是共享基础设施（maccms 通用解析、legacy 兼容层、rankings 加载器），
删不掉也不该删。真正的判据是**源名常量被引用的地方**。

做法：从 `provider_*.go` 收集所有 `sourceXxx = "yyy"` 常量，再看每个源名
在哪些非测试文件里出现。出现次数多 = 耦合深，迁移成本高。

用法：python3 scripts/audit_builtin_sources.py [--json]
退出码：0 = 主程序无源实现；1 = 还有残留。
"""
from __future__ import annotations

import json
import os
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CORE = ROOT / 'native' / 'core'


def resolve_modules_root() -> pathlib.Path:
    """模块根目录解析，与 test/modules/modules_root.mjs 同一顺序。

    1. 环境变量 WEFT_MODULES_DIR；2. 仓库内 <repo>/modules；
    3. 仓库外 <repo>/../modules（并列双仓库）；4. 回落仓库内。
    """
    override = os.environ.get('WEFT_MODULES_DIR')
    if override:
        return pathlib.Path(override).resolve()
    in_repo = ROOT / 'modules'
    if in_repo.is_dir():
        return in_repo
    sibling = ROOT.parent / 'modules'
    if sibling.is_dir():
        return sibling
    return in_repo


def collect_constants() -> dict[str, str]:
    """收集 `sourceXxx = "yyy"` 形式的源名常量。"""
    found: dict[str, str] = {}
    for path in CORE.glob('provider_*.go'):
        if path.name.endswith('_test.go'):
            continue
        for match in re.finditer(
            r'^\s*(source[A-Za-z0-9]+)\s*=\s*"([a-z0-9_-]+)"', path.read_text(encoding='utf-8'), re.M
        ):
            found[match.group(1)] = match.group(2)
    return found


def main() -> int:
    constants = collect_constants()
    files = [
        p for p in CORE.glob('*.go')
        if not p.name.endswith('_test.go')
    ]
    sources: dict[str, dict] = {}
    for name, value in constants.items():
        hits = []
        for path in files:
            text = path.read_text(encoding='utf-8')
            count = text.count(name)
            if count:
                hits.append((path.name, count))
        sources[value] = {
            'constant': name,
            'files': len(hits),
            'refs': sum(count for _, count in hits),
            'where': [name for name, _ in hits],
        }

    module_root = resolve_modules_root()
    strict = '--strict' in sys.argv
    if module_root.is_dir():
        modules = {p.name for p in module_root.iterdir() if p.is_dir()}
        skip = False
    elif strict:
        print(f'错误（--strict）：缺少模块目录：{module_root}')
        return 1
    else:
        # G4：私有模块仓库不在本仓库检出里，缺目录不应让盘点脚本崩溃。
        # 此时无法判定"是否已有模块"，跳过 hasModule 标注与 pending 判定，
        # 只输出盘点结果并返回 0。
        modules = set()
        skip = True
        print(f'提示：缺少模块目录 {module_root}（私有仓库未检出），'
              f'跳过"已迁移/待迁移"判定；用 --strict 要求必须存在。\n')

    for value, info in sources.items():
        info['hasModule'] = value in modules

    if skip:
        if '--json' in sys.argv:
            print(json.dumps(sources, ensure_ascii=False, indent=2))
        else:
            print(f'内置源常量 {len(sources)} 个（仅盘点，未判定迁移状态）')
        return 0

    pending = {k: v for k, v in sources.items() if not v['hasModule']}
    if '--json' in sys.argv:
        print(json.dumps(sources, ensure_ascii=False, indent=2))
    else:
        print(f'内置源常量 {len(sources)} 个，已有模块 {len(sources) - len(pending)} 个，待迁移 {len(pending)} 个\n')
        if pending:
            print(f'{"源名":20} {"引用":>5} {"文件":>5}  出现位置')
            for value, info in sorted(pending.items(), key=lambda kv: -kv[1]['refs']):
                where = ', '.join(info['where'][:4])
                more = ' …' if len(info['where']) > 4 else ''
                print(f'{value:20} {info["refs"]:>5} {info["files"]:>5}  {where}{more}')
    return 0 if not pending else 1


if __name__ == '__main__':
    sys.exit(main())
