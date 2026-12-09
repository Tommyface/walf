#!/usr/bin/env python3
"""检查 import / export / part 的断链与规范。

三件事：
1. **断链**：相对路径必须能解析到真实文件。删转发壳、搬目录后最容易断。
2. **绕路**：`lib/data/x.dart` 里写 `../data/y.dart` 能解析但绕了一圈，
   应写成 `./y.dart`。绕路写法在后续搬目录时更容易断。
3. **顶层平铺**：`lib/` 根目录只允许 `main.dart`。其余文件必须落在分层目录里。

用法：python3 scripts/check_imports.py
退出码：0 = 通过；1 = 有问题。
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LIB = ROOT / 'lib'
DIRECTIVE = re.compile(r"""(import|export|part)\s+(['"])([^'"]+)\2;""")
ALLOWED_ROOT = {'main.dart'}


def main() -> int:
    broken: list[str] = []
    detour: list[str] = []
    flat: list[str] = []

    for path in sorted(LIB.rglob('*.dart')):
        rel = path.relative_to(LIB)
        if len(rel.parts) == 1 and rel.name not in ALLOWED_ROOT:
            flat.append(f'lib/{rel}')
        for match in DIRECTIVE.finditer(path.read_text(encoding='utf-8')):
            target = match.group(3)
            if target.startswith(('package:', 'dart:')):
                continue
            resolved = (path.parent / target).resolve()
            if not resolved.exists():
                broken.append(f'lib/{rel}: {target}')
                continue
            # 绕路：`../<自己所在目录名>/x` 且解析后确实在同目录。
            # 只看字面会误判：`lib/feature/home/domain/` 的上级也叫 `domain`，
            # 它的 `../../../domain/models.dart` 指向 `lib/domain/`，是正确写法。
            own_dir = rel.parent.name
            marker = f'../{own_dir}/'
            if own_dir and target.startswith(marker):
                rest = target[len(marker):]
                if (path.parent / f'./{rest}').resolve().exists():
                    detour.append(f'lib/{rel}: {target} → 应写成 ./...')

    problems = len(broken) + len(detour) + len(flat)
    print(f'断链 {len(broken)} / 绕路 {len(detour)} / 顶层平铺 {len(flat)}')
    for item in broken:
        print(f'  断链 {item}')
    for item in detour:
        print(f'  绕路 {item}')
    for item in flat:
        print(f'  平铺 {item}')
    if problems:
        return 1
    print('import 规范：通过')
    return 0


if __name__ == '__main__':
    sys.exit(main())
