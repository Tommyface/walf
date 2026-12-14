#!/usr/bin/env python3
"""S0 冻结检查：内置站源实现不得再增长。

规则（重构方案 v2 · S0）：
  1. native/core/provider_*.go 的文件数不得超过基线；
  2. 内置源声明清单（source_registry.go 的 builtinSourceSpecs 条目数）不得超过基线；
  3. 分发链里仍内联引用的内置源（source_*.go 各张 map 表的 sourceXxx 键）不得超过基线；
  4. 新增源必须以模块形式提交（modules/<id>/{manifest.json,main.js}）。

为什么同时看第 2、3 条：
  S7 迁移把 builtinSourceSpecs 清空后，第 2 条恒为 0，门禁会误报「内置源 0 个」而假绿。
  实际上 yeguo / dsd / huangdou 等实现仍被 source_search.go / source_rankings.go /
  source_categories.go 等分发表直接引用——这些才是真实仍生效的内置源。第 3 条把这些
  分发链引用纳入冻结口径，让报数与实际调用链一致，避免声明清单清零后门被悄悄绕过。

基线文件：native/core/provider_freeze_baseline.json
更新基线：python3 scripts/check_provider_freeze.py --update

在 CI 里作为独立步骤运行，失败即拒绝合并。
"""

import argparse
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CORE = ROOT / "native" / "core"
BASELINE = CORE / "provider_freeze_baseline.json"
SPEC_FILE = CORE / "source_registry.go"
CONST_FILE = CORE / "provider_common.go"


def provider_files():
    return sorted(p.name for p in CORE.glob("provider_*.go") if not p.name.endswith("_test.go"))


def builtin_spec_count():
    text = SPEC_FILE.read_text(encoding="utf-8")
    # 只统计 builtinSourceSpecs 字面量里的条目：每条形如 {ID: sourceXxx, ...}
    start = text.find("var builtinSourceSpecs = []sourceSpec{")
    if start < 0:
        raise SystemExit("找不到 builtinSourceSpecs 定义，检查 source_registry.go")
    end = text.find("\n}", start)
    block = text[start:end]
    return len(re.findall(r"\{ID:\s*source", block))


def source_const_map():
    """从 provider_common.go 的 const 块解析 sourceXxx = "yyy" 映射。"""
    text = CONST_FILE.read_text(encoding="utf-8")
    return dict(re.findall(r'(source[A-Z][A-Za-z0-9]*)\s*=\s*"([^"]+)"', text))


def dispatch_files():
    return sorted(
        p for p in CORE.glob("source_*.go")
        if not p.name.endswith("_test.go") and p.name != "source_registry.go"
    )


def dispatched_source_ids():
    """扫描分发链各张 map 表里的 sourceXxx 键，解析为源 id。

    覆盖 source_search.go / source_rankings.go / source_categories.go 等所有
    source_*.go 非测试文件；parse 不到的常量名原样保留，避免漏报。
    """
    consts = source_const_map()
    ids = set()
    for path in dispatch_files():
        text = path.read_text(encoding="utf-8")
        for const_name in re.findall(r"(?m)^\s*(source[A-Z][A-Za-z0-9]*)\s*:", text):
            ids.add(consts.get(const_name, const_name))
    return sorted(ids)


def current():
    return {
        "providers": provider_files(),
        "builtinSpecs": builtin_spec_count(),
        "dispatchedSources": dispatched_source_ids(),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--update", action="store_true", help="用当前状态重写基线（仅重构阶段使用）")
    options = parser.parse_args()

    state = current()
    if options.update:
        BASELINE.write_text(json.dumps(state, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(
            f"[基线已更新] provider 文件 {len(state['providers'])} 个，"
            f"声明内置源 {state['builtinSpecs']} 个，"
            f"分发链内联源 {len(state['dispatchedSources'])} 个（{'、'.join(state['dispatchedSources'])}）"
        )
        return 0

    if not BASELINE.exists():
        print("[失败] 缺少基线文件，先运行 --update")
        return 1
    baseline = json.loads(BASELINE.read_text(encoding="utf-8"))
    base_dispatched = baseline.get("dispatchedSources")
    if base_dispatched is None:
        print("[失败] 基线缺少 dispatchedSources 字段，请运行 python3 scripts/check_provider_freeze.py --update 更新基线")
        return 1

    failures = []
    added = [name for name in state["providers"] if name not in baseline["providers"]]
    if added:
        failures.append(
            "新增了内置站源实现文件：" + "、".join(added)
            + "\n  → 新站源必须做成 zip 模块（modules/<id>/），不要改 native/core/"
        )
    if state["builtinSpecs"] > baseline["builtinSpecs"]:
        failures.append(
            f"声明内置源清单从 {baseline['builtinSpecs']} 增长到 {state['builtinSpecs']}"
            "\n  → 新站源必须做成 zip 模块，不要往 builtinSourceSpecs 里加"
        )
    new_dispatched = [sid for sid in state["dispatchedSources"] if sid not in base_dispatched]
    if new_dispatched:
        failures.append(
            "新增内置源接入分发链：" + "、".join(new_dispatched)
            + "\n  → 即使 builtinSourceSpecs 为空，往 source_*.go 分发表加源同样绕过了模块冻结"
        )
    if state["builtinSpecs"] < baseline["builtinSpecs"]:
        print(f"[提示] 声明内置源已减少到 {state['builtinSpecs']} 个，重构有进展；")
        print("       完成迁移后请运行 python3 scripts/check_provider_freeze.py --update 收紧基线")
    removed_dispatched = [sid for sid in base_dispatched if sid not in state["dispatchedSources"]]
    if removed_dispatched:
        print(f"[提示] 分发链内联源已减少：{'、'.join(removed_dispatched)}；")
        print("       迁移完成后请运行 --update 收紧基线")

    if failures:
        print("[失败] 内置站源冻结被破坏：")
        for item in failures:
            print("  - " + item)
        return 1
    print(
        f"[通过] 内置站源未增长：provider 文件 {len(state['providers'])} 个，"
        f"声明内置源 {state['builtinSpecs']} 个（S7 后已清空），"
        f"分发链内联源 {len(state['dispatchedSources'])} 个（{'、'.join(state['dispatchedSources'])}）"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
