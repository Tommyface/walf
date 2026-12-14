#!/usr/bin/env python3
"""校验每个 AppFailure 抛出点都标了 severity。

`severity` 决定失败怎么呈现给用户；漏标会退回按 kind 推导，
对「同类错误、不同场景」的情况会呈现错强度（如海报解析失败弹阻断级错误页）。

用法：python3 scripts/check_severity.py
退出码：0 = 通过；1 = 有未标注点。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# 这两个文件包含 AppFailure 的构造定义本身（bridge_errors 是旧位置、
# failure.dart 是 G1 迁移后的新位置），不是"抛出点"，跳过计数。
SKIP = {'bridge_errors.dart', 'failure.dart'}


def call_span(src: str, start: int) -> str:
    depth = 0
    for i in range(start, len(src)):
        if src[i] == '(':
            depth += 1
        elif src[i] == ')':
            depth -= 1
            if depth == 0:
                return src[start:i + 1]
    return src[start:]


def main() -> int:
    missing: list[str] = []
    total = 0
    for path in sorted((ROOT / 'lib').rglob('*.dart')):
        if path.name in SKIP:
            continue
        src = path.read_text(encoding='utf-8')
        for match in re.finditer(r'AppFailure\(', src):
            total += 1
            span = call_span(src, match.end() - 1)
            if 'severity:' not in span:
                line = src[: match.start()].count('\n') + 1
                missing.append(f'{path.relative_to(ROOT)}:{line}')
    if missing:
        print(f'severity 覆盖：{total - len(missing)}/{total}，未标注 {len(missing)} 处')
        for item in missing:
            print(f'  {item}')
        return 1
    print(f'severity 覆盖：{total}/{total} 全部标注')
    return 0


if __name__ == '__main__':
    sys.exit(main())
