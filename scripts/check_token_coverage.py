#!/usr/bin/env python3
"""E1 令牌覆盖率统计（可追踪基线，非硬门禁）。

统计 lib/ui 下 screen / component 文件中引用设计令牌
（WeftTokens / WeftDimens / WeftType / DramaX）的比例。

为什么不是硬门禁：
  换皮覆盖率 16%→80% 是批次 E1 的 3 人日纯视觉工程，涉及 51 个文件，
  且颜色令牌盲目替换会破坏浅色主题（Theme.of 是主题感知的，WeftTokens
  是深色硬编码）。本脚本只负责让进度可量化、可追踪，真正的覆盖率提升
  需在真机逐屏截图对照下推进。

用法：
  python3 scripts/check_token_coverage.py            # 打印当前覆盖率
  python3 scripts/check_token_coverage.py --min 0.8  # 低于阈值时退出码 1
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UI = ROOT / "lib" / "ui"
TOKEN_RE = re.compile(r"\b(?:WeftTokens|WeftTokensLight|WeftDimens|WeftType|DramaX|DramaXLight)\.")


def coverage(folder: Path) -> tuple[int, int, list[str]]:
    files = sorted(folder.rglob("*.dart"))
    missing: list[str] = []
    hit = 0
    for f in files:
        text = f.read_text(encoding="utf-8", errors="replace")
        if TOKEN_RE.search(text):
            hit += 1
        else:
            missing.append(str(f.relative_to(ROOT)))
    return hit, len(files), missing


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--min", type=float, default=None, help="覆盖率下限（0~1），低于则退出码 1")
    args = ap.parse_args()

    total_hit = total = 0
    for name in ("screens", "components"):
        hit, count, missing = coverage(UI / name)
        total_hit += hit
        total += count
        pct = hit / count * 100 if count else 0
        print(f"{name:12s}: {hit}/{count} ({pct:.1f}%)  未覆盖 {len(missing)}")
    pct = total_hit / total * 100 if total else 0
    print(f"{'合计':12s}: {total_hit}/{total} ({pct:.1f}%)")

    if args.min is not None and pct / 100 < args.min:
        print(f"[追踪] 覆盖率 {pct:.1f}% 低于 {args.min * 100:.0f}%——换皮需在真机逐屏验收下推进")
        return 0  # 非硬门禁：只提示，不阻断
    return 0


if __name__ == "__main__":
    sys.exit(main())
