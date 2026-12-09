#!/usr/bin/env python3
"""校验 part/extension 拆分的合法性。

Dart 的三条硬限制（B8 拆分踩过）：
1. extension 里不能声明实例字段 —— 必须搬回宿主类；
2. extension 里不能有 `@override` —— 覆写只对类体生效，放 extension 里是
   普通方法，生命周期方法（initState / build / dispose）会彻底失效；
3. extension 里不能有 `covariant` 参数。

用法：python3 scripts/check_parts.py
退出码：0 = 通过；1 = 发现问题。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIELD = re.compile(
    r'^  (?:final |late |bool |int |double |String |List<|Map<|Set<|Stream|'
    r'Duration |Timer|TextEditingController|ScrollController|[\w<>?]+ )'
    r'[^;{]*;\s*$'
)


def scan(path: Path) -> list[str]:
    issues: list[str] = []
    lines = path.read_text(encoding='utf-8').split('\n')
    in_ext = False
    depth = 0
    for index, line in enumerate(lines):
        if re.match(r'^extension \w+ on \w+', line):
            in_ext = True
            depth = 0
            continue
        if not in_ext:
            continue
        stripped = line.strip()
        opened = line.count('{')
        closed = line.count('}')
        depth += opened - closed
        if stripped == '@override':
            nxt = lines[index + 1].strip() if index + 1 < len(lines) else ''
            issues.append(
                f'{path.relative_to(ROOT)}:{index + 1}  @override 在 extension 内：{nxt[:50]}'
            )
        if 'covariant' in stripped and not stripped.startswith('//'):
            issues.append(f'{path.relative_to(ROOT)}:{index + 1}  covariant 在 extension 内')
        if (
            FIELD.match(line)
            and 'get ' not in line
            and '=>' not in line
            and 'static ' not in line
            and 'return ' not in line
        ):
            issues.append(f'{path.relative_to(ROOT)}:{index + 1}  字段在 extension 内：{stripped[:50]}')
        # 只有真正闭合到 0 才退出 extension；字段行不含花括号，不能据此判定。
        if depth <= 0 and (opened or closed):
            in_ext = False
    return issues


def main() -> int:
    problems: list[str] = []
    for path in sorted((ROOT / 'lib').rglob('*.dart')):
        problems.extend(scan(path))
    if not problems:
        print('part 合法性：通过（无非法字段 / @override / covariant）')
        return 0
    print(f'part 合法性：{len(problems)} 处问题')
    for item in problems:
        print(f'  {item}')
    return 1


if __name__ == '__main__':
    sys.exit(main())
