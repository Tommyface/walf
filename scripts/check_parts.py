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

Go 覆盖：旧版只 `rglob('lib/**/*.dart')`，native/ 下 9 个超长文件从无门禁。
现在一并扫描 `native/**/*.go`（含 `_test.go`：测试也是手写代码，同样该有上限）。
三禁只作用于 Dart —— Go 没有 extension 语法，套上去只会产生噪声。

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
# Go 生成文件按惯例在文件头带这行声明；当前仓库没有，留着防将来引入。
GENERATED_GO = re.compile(r'^// Code generated .* DO NOT EDIT\.$', re.M)
FIELD = re.compile(
    r'^  (?:final |late |bool |int |double |String |List<|Map<|Set<|Stream|'
    r'Duration |Timer|TextEditingController|ScrollController|[\w<>?]+ )'
    r'[^;{]*;\s*$'
)
# Flutter 框架按名字调用的生命周期方法。搬进 extension 会变成普通方法，
# 框架不再调用，组件静默失效（与 @override 同类问题，但源码里常漏标）。
LIFECYCLE = re.compile(
    r'^\s*(?:@override\s*)?(?:void|Widget|Future<void>|bool)\s+'
    r'(initState|dispose|build|didChangeDependencies|didUpdateWidget|'
    r'didChangeAppLifecycleState|deactivate|activate|reassemble)\s*\('
)


def label(path: Path) -> str:
    """相对仓库根的路径；ROOT 之外（如临时目录）退回绝对路径。

    旧版直接 `path.relative_to(ROOT)`，扫到 ROOT 外的文件会抛 ValueError 崩掉，
    门禁变成「报错」而不是「报告问题」。
    """
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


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
                f'{label(path)}:{index + 1}  @override 在 extension 内：{nxt[:50]}'
            )
        # 漏标 @override 的生命周期方法同样是坑：搬进 extension 后框架不再调用，
        # 而旧版只查 @override 字面量，这种写法完全检测不到。
        # player_screen.dart 的 initState/dispose/didChangeDependencies 全都没标。
        lifecycle = LIFECYCLE.match(line)
        if lifecycle:
            issues.append(
                f'{label(path)}:{index + 1}  生命周期方法在 extension 内（框架不会再调用）：'
                f'{lifecycle.group(1)}'
            )
        if 'covariant' in stripped and not stripped.startswith('//'):
            issues.append(f'{label(path)}:{index + 1}  covariant 在 extension 内')
        if (
            FIELD.match(line)
            and 'get ' not in line
            and '=>' not in line
            and 'static ' not in line
            and 'return ' not in line
        ):
            issues.append(f'{label(path)}:{index + 1}  字段在 extension 内：{stripped[:50]}')
        # 只有真正闭合到 0 才退出 extension；字段行不含花括号，不能据此判定。
        if depth <= 0 and (opened or closed):
            in_ext = False
    return issues


def line_count(text: str) -> int:
    """按行数计，末尾换行不额外算一行。

    旧版用 `split('\\n')`，文件以换行结尾时会多算一行 —— 恰好 500 行的文件
    会被判成 501 而挂掉门禁。按 `wc -l` 的语义计数才符合「≤500 行」的承诺。
    """
    if not text:
        return 0
    return text.count('\n') + (0 if text.endswith('\n') else 1)


def handwritten_sources() -> list[Path]:
    """参与行数门禁的手写源文件：Dart 与 Go。生成文件不计。"""
    paths: list[Path] = []
    for path in sorted((ROOT / 'lib').rglob('*.dart')):
        if GENERATED.search(path.name):
            continue
        paths.append(path)
    for path in sorted((ROOT / 'native').rglob('*.go')):
        paths.append(path)
    return paths


def oversized() -> list[tuple[int, Path]]:
    """手写源文件中超过 MAX_LINES 的，按行数降序。生成文件不计。"""
    found: list[tuple[int, Path]] = []
    for path in handwritten_sources():
        text = path.read_text(encoding='utf-8')
        if GENERATED_GO.search(text):
            continue
        count = line_count(text)
        if count > MAX_LINES:
            found.append((count, path))
    return sorted(found, reverse=True)


def main() -> int:
    strict = '--strict' in sys.argv[1:]
    problems: list[str] = []
    # 三禁只对 Dart 有意义：Go 没有 extension 语法，套上去只会产生噪声。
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
        # 局部变量不能叫 label：会遮蔽同名的路径标签函数。
        title = '行数门禁' if strict else '行数告警'
        print(f'{title}：{len(big)} 个文件超过 {MAX_LINES} 行（生成文件不计）')
        for count, path in big:
            print(f'  {label(path)}  {count} 行  超出 {count - MAX_LINES}')
    else:
        print(f'行数门禁：通过（手写源文件均 ≤ {MAX_LINES} 行）')

    if problems:
        return 1
    if big and strict:
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
