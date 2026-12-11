#!/usr/bin/env python3
"""清单 schema2 的 health 块：健康度与数据驱动下架。

health 由运行时观测写入（probe / 上报），build_registry 只做合并与校验，
不自己编造成功率。判定规则写在这里，客户端与服务端读到同一份口径：

  verdict = retired_suggested  failureDays >= 7 且 successRate < 0.20
  verdict = degraded           successRate < 0.60
  verdict = healthy            successRate >= 0.60
  verdict = unknown            还没有观测样本

failureDays 是「连续失败天数」，不是累计失败次数——连续才有下架意义。
"""

from __future__ import annotations

import json
import pathlib

RATE_MIN = 0.0
RATE_MAX = 1.0
LATENCY_MAX_MS = 120_000
RETIRE_MONTH_DAYS = 7
RETIRE_RATE = 0.20
DEGRADED_RATE = 0.60


def default_health() -> dict:
    return {
        "successRate": None,
        "avgLatencyMs": None,
        "checkedAt": "",
        "failureDays": 0,
        "verdict": "unknown",
    }


def verdict_for(success_rate, failure_days: int) -> str:
    if success_rate is None:
        return "retired_suggested" if failure_days >= RETIRE_MONTH_DAYS else "unknown"
    if failure_days >= RETIRE_MONTH_DAYS and success_rate < RETIRE_RATE:
        return "retired_suggested"
    if success_rate < DEGRADED_RATE:
        return "degraded"
    return "healthy"


def normalize_health(raw) -> dict:
    health = default_health()
    if not isinstance(raw, dict):
        return health
    rate = raw.get("successRate")
    if isinstance(rate, (int, float)) and RATE_MIN <= float(rate) <= RATE_MAX:
        health["successRate"] = round(float(rate), 4)
    latency = raw.get("avgLatencyMs")
    if isinstance(latency, (int, float)) and 0 <= float(latency) <= LATENCY_MAX_MS:
        health["avgLatencyMs"] = int(latency)
    checked = raw.get("checkedAt")
    if isinstance(checked, str) and len(checked) <= 40:
        health["checkedAt"] = checked.strip()
    days = raw.get("failureDays")
    if isinstance(days, int) and 0 <= days <= 3650:
        health["failureDays"] = days
    health["verdict"] = verdict_for(health["successRate"], health["failureDays"])
    return health


def load_health(path) -> dict:
    """读运行时观测文件：{"<id>": {"successRate":…, …}, …}。文件不存在返回空表。"""
    if not path:
        return {}
    target = pathlib.Path(path)
    if not target.exists():
        return {}
    try:
        data = json.loads(target.read_text(encoding="utf-8"))
    except (ValueError, OSError):
        return {}
    if not isinstance(data, dict):
        return {}
    out = {}
    for module_id, raw in data.items():
        if isinstance(module_id, str) and module_id:
            out[module_id] = normalize_health(raw)
    return out


def merge_health(entry: dict, health: dict) -> dict:
    entry["health"] = health.get(entry["id"]) if health else None
    if entry["health"] is None:
        entry["health"] = default_health()
    return entry


def check_entry(module_id: str, health) -> list[str]:
    """校验已写入清单的 health 块，返回问题列表。"""
    problems = []
    if not isinstance(health, dict):
        return [f"{module_id}: health 不是对象"]
    expected = set(default_health())
    missing = expected - set(health)
    extra = set(health) - expected
    if missing:
        problems.append(f"{module_id}: health 缺字段 {sorted(missing)}")
    if extra:
        problems.append(f"{module_id}: health 多字段 {sorted(extra)}")
    rate = health.get("successRate")
    if rate is not None and not (isinstance(rate, (int, float)) and RATE_MIN <= float(rate) <= RATE_MAX):
        problems.append(f"{module_id}: successRate 越界（{rate}）")
    latency = health.get("avgLatencyMs")
    if latency is not None and not (isinstance(latency, int) and 0 <= latency <= LATENCY_MAX_MS):
        problems.append(f"{module_id}: avgLatencyMs 不是非负整数（{latency}）")
    days = health.get("failureDays")
    if not isinstance(days, int) or days < 0:
        problems.append(f"{module_id}: failureDays 不是非负整数（{days}）")
    verdict = health.get("verdict")
    if verdict not in {"unknown", "healthy", "degraded", "retired_suggested"}:
        problems.append(f"{module_id}: verdict 非法（{verdict}）")
    elif isinstance(rate, (int, float)) and isinstance(days, int):
        expected_verdict = verdict_for(float(rate), days)
        if verdict != expected_verdict:
            problems.append(f"{module_id}: verdict 与观测值不符（{verdict} != {expected_verdict}）")
    return problems
