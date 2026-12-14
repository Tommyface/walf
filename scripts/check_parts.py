#!/usr/bin/env python3
"""校验 part/extension 拆分的合法性，并检查单文件行数上限。

Dart 的三条硬限制（B8 拆分踩过）：
1. extension 里不能声明实例字段 —— 必须搬回宿主类；
2. extension 里不能有 `@override` —— 覆写只对类体生效，放 extension 里是
   普通方法，生命周期方法（initState / build / dispose）会彻底失效；
3. extension 里不能有 `covariant` 参数。

行数门禁：交接文档承诺「单文件 ≤500 行」，但旧版脚本只查 part 合法性、
不查行数，约束形同虚设。这里补上：手写源文件超过 MAX_LINES 会被列出。
生成文件（`*.g.dart`）不计入 —— 它们由 drift/build_runner 产出，人工无法拆。

用法：python3 scripts/check_parts.py [--strict]
退出码：0 = 通过；1 = 发现问题。
默认行数超限只告警（现状有历史超限文件，避免一上线就红）；
加 --strict 后行数超限也算失败，用于新增代码的强约束。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAX_LINES = 500
GENERATED = re.compile(r'\.g\.dart$')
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


def oversized() -> list[tuple[int, Path]]:
    """手写源文件中超过 MAX_LINES 的，按行数降序。生成文件不计。"""
    found: list[tuple[int, Path]] = []
    for path in sorted((ROOT / 'lib').rglob('*.dart')):
        if GENERATED.search(path.name):
            continue
        count = len(path.read_text(encoding='utf-8').split('\n'))
        if count > MAX_LINES:
            found.append((count, path))
    return sorted(found, reverse=True)


def main() -> int:
    strict = '--strict' in sys.argv[1:]
    problems: list[str] = []
    for path in sorted((ROOT / 'lib').rglob('*.dart')):
        problems.extend(scan(path))
    if not problems:
        print('part 合法性：通过（无非法字段 / @override / covariant）')
    else:
        print(f'part 合法性：{len(problems)} 处问题')
        for item in problems:
            print(f'  {item}')

    big = oversized()
    if big:
        label = '行数门禁' if strict else '行数告警'
        print(f'{label}：{len(big)} 个文件超过 {MAX_LINES} 行（生成文件不计）')
        for count, path in big:
            print(f'  {path.relative_to(ROOT)}  {count} 行  超出 {count - MAX_LINES}')
    else:
        print(f'行数门禁：通过（手写源文件均 ≤ {MAX_LINES} 行）')

    if problems:
        return 1
    if big and strict:
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
