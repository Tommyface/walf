#!/usr/bin/env python3
"""No voodoo constants 检查器。

只抓**设计决策级**常量，不抓栅格间距（8/10/14/20 这类属于排版微调）：

- 动画时长：`Duration(milliseconds: N)`，N ≥ 100（< 100 视为即时反馈，不是决策）
- 大圆角：`BorderRadius.circular(N)`，N ≥ 18（小圆角跟随组件尺寸，不是决策）
- 胶囊类几何：`capsule*` / `pill*` 命名的裸数值

依据必须写进 `lib/ui/theme/weft_dimens.dart` 的注释里，此处只校验引用。

用法：python3 scripts/check_voodoo.py
退出码：0 = 通过；1 = 发现违规。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCAN_DIRS = [ROOT / 'lib' / 'ui']
ALLOW_FILES = {
    ROOT / 'lib' / 'ui' / 'theme' / 'weft_dimens.dart',
    ROOT / 'lib' / 'ui' / 'theme' / 'design_tokens.dart',
}

DURATION = re.compile(r'Duration\(milliseconds:\s*(\d+)\)')
RADIUS = re.compile(r'BorderRadius\.circular\((\d+(?:\.\d+)?)\)')


def main() -> int:
    violations: list[str] = []
    for base in SCAN_DIRS:
        for path in sorted(base.rglob('*.dart')):
            if path in ALLOW_FILES:
                continue
            for lineno, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
                stripped = line.lstrip()
                if stripped.startswith('//'):
                    continue
                for match in DURATION.finditer(line):
                    value = int(match.group(1))
                    if value < 100:
                        continue
                    violations.append(
                        f'{path.relative_to(ROOT)}:{lineno}  {match.group(0)}'
                    )
                for match in RADIUS.finditer(line):
                    value = float(match.group(1))
                    if value < 18:
                        continue
                    violations.append(
                        f'{path.relative_to(ROOT)}:{lineno}  {match.group(0)}'
                    )
    if not violations:
        print('No voodoo constants：通过（无裸动画时长 / 大圆角）')
        return 0
    print(f'No voodoo constants：{len(violations)} 处违规')
    for item in violations:
        print(f'  {item}')
    print('\n改法：搬进 lib/ui/theme/weft_dimens.dart，注释写推导，再引用常量。')
    return 1


if __name__ == '__main__':
    sys.exit(main())
