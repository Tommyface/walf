#!/usr/bin/env python3
"""把运行时观测折算成下架建议清单。

输入是 probe_modules.py --health-out 产出的观测文件，输出是一张表 + 可选的
`build_registry.py` 参数，不直接改 registry——改清单是要人签字的动作。

用法：
  python3 scripts/probe_modules.py --health-out ../modules/health-observed.json
  python3 scripts/health_report.py ../modules/health-observed.json
  python3 scripts/health_report.py ../modules/health-observed.json --args

退出码：0 = 无需处理；1 = 存在建议下架的源（CI 里当提醒用，不当失败）。
"""
from __future__ import annotations

import argparse
import json
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import registry_health  # noqa: E402

VERDICT_ORDER = {'retired_suggested': 0, 'degraded': 1, 'unknown': 2, 'healthy': 3}
VERDICT_LABEL = {
    'retired_suggested': '建议下架',
    'degraded': '降级',
    'unknown': '无观测',
    'healthy': '正常',
}


def load(path: pathlib.Path) -> dict[str, dict]:
    raw = json.loads(path.read_text(encoding='utf-8'))
    out = {}
    for module_id, value in raw.items():
        out[module_id] = registry_health.normalize_health(value)
    return out


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('observed', help='probe_modules.py --health-out 产出的文件')
    parser.add_argument('--args', action='store_true', help='输出 build_registry.py 的参数行')
    options = parser.parse_args()

    path = pathlib.Path(options.observed)
    if not path.exists():
        print(f'[失败] 观测文件不存在：{path}')
        return 1

    health = load(path)
    if not health:
        print('[失败] 观测文件为空')
        return 1

    rows = sorted(health.items(), key=lambda item: (VERDICT_ORDER.get(item[1]['verdict'], 9), item[0]))
    print(f'{"模块":22} {"结论":8} {"成功率":8} {"延迟":8} {"连续失败":8} 观测时间')
    for module_id, item in rows:
        rate = '-' if item['successRate'] is None else f'{item["successRate"] * 100:.0f}%'
        latency = '-' if item['avgLatencyMs'] is None else f'{item["avgLatencyMs"]}ms'
        print(f'{module_id:22} {VERDICT_LABEL[item["verdict"]]:8} {rate:8} {latency:8} '
              f'{item["failureDays"]:8} {item["checkedAt"] or "-"}')

    counts = {}
    for _, item in rows:
        counts[item['verdict']] = counts.get(item['verdict'], 0) + 1
    print()
    print('汇总：' + '  '.join(f'{VERDICT_LABEL[k]} {v}' for k, v in sorted(counts.items(), key=lambda kv: VERDICT_ORDER[kv[0]])))

    retired = [module_id for module_id, item in rows if item['verdict'] == 'retired_suggested']
    if retired:
        print()
        print('建议下架：' + '、'.join(retired))
        print('落地命令（人工确认后执行）：')
        args = []
        for module_id in retired:
            args.append(f'--state {module_id}=retired')
            args.append(f'--reason {module_id}=连续 {health[module_id]["failureDays"]} 天成功率 '
                        f'{health[module_id]["successRate"]}')
        if options.args:
            print('python3 scripts/build_registry.py ../modules --out ../modules '
                  '--base-url https://tommyfac.ccwu.cc/tomguo --health ' + str(path) + ' ' + ' '.join(args))
        else:
            print('  ' + ' '.join(args) + '（加 --args 输出完整命令）')
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
