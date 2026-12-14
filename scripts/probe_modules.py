#!/usr/bin/env python3
"""探测每个模块的站点状态，区分「模块有问题」与「网络/站点有问题」。

四类判定：
- `ok`：首页 200 且能抓到内容 → 可以做真实 fixture
- `blocked`：DNS 可解析但 TCP 连不上（超时 / 连接重置）→ 网络层阻断，非模块问题
- `rejected`：站点返回 403 / 401 → 站点侧拒绝（UA 或地域）
- `signed`：站点要求签名，无签名返回业务错误码 → 模块签名逻辑需真实密钥
- `redirect`：站点根重定向到别处 → 需要跟随

用法：python3 scripts/probe_modules.py [--json]
"""
from __future__ import annotations

import json
import pathlib
import socket
import subprocess
import sys
from datetime import datetime, timezone

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import registry_health  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parent.parent
MODULES = ROOT.parent / 'modules'
UA = (
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36'
)


def dns_ok(host: str) -> bool:
    try:
        socket.getaddrinfo(host, 443)
        return True
    except OSError:
        return False


def http(host: str, path: str = '/') -> tuple[int, int, str, int]:
    """返回 (状态码, 字节数, 前 120 字节, 耗时毫秒)。"""
    try:
        result = subprocess.run(
            [
                'curl', '-sS', '-L', '--max-time', '12',
                '-A', UA, '-o', '/tmp/probe.body',
                '-w', '%{http_code} %{time_total}',
                f'https://{host}{path}',
            ],
            capture_output=True, text=True, timeout=20,
        )
        parts = result.stdout.split()
        code = int(parts[0] or 0) if parts else 0
        seconds = float(parts[1]) if len(parts) > 1 else 0.0
        body = pathlib.Path('/tmp/probe.body').read_text(errors='ignore') if pathlib.Path('/tmp/probe.body').exists() else ''
        return code, len(body), body[:120], int(seconds * 1000)
    except (subprocess.TimeoutExpired, ValueError):
        return 0, 0, '', 12000


def classify(host: str) -> tuple[str, str, int]:
    if not dns_ok(host):
        return 'no-dns', 'DNS 解析失败', 0
    code, size, head, latency = http(host)
    if code == 0:
        return 'blocked', 'DNS 可解析但 TCP 连不上（网络层阻断）', latency
    if code in (401, 403):
        return 'rejected', f'站点拒绝（HTTP {code}）', latency
    if code in (301, 302, 307, 308):
        return 'redirect', f'根路径重定向（HTTP {code}）', latency
    if '签名' in head or '"code":122' in head:
        return 'signed', '要求签名，无签名返回业务错误', latency
    if code == 200 and size > 500:
        return 'ok', f'正常（{size} 字节）', latency
    if code == 200:
        return 'thin', f'200 但内容过少（{size} 字节）', latency
    return 'unknown', f'HTTP {code}', latency


def observe(state: str, latency_ms: int, previous) -> dict:
    """把一次探测折算成 health 观测：成功率按本次结果给 1/0，连续失败天数累加。

    口径与 scripts/registry_health.py 一致，但不在这里复算 verdict 规则——
    只写原始观测，结论由 registry_health 统一算，避免两处规则漂移。
    """
    ok = state in ('ok', 'thin', 'signed')
    now = datetime.now(timezone.utc)
    today = now.strftime('%Y-%m-%d')
    prior_days = 0
    prior_day = ''
    if isinstance(previous, dict):
        if isinstance(previous.get('failureDays'), int):
            prior_days = max(0, previous['failureDays'])
        if isinstance(previous.get('checkedAt'), str):
            prior_day = previous['checkedAt'][:10]
    if ok:
        failure_days = 0
    elif prior_day == today:
        # 同一天重复探测不累加：failureDays 是「连续失败天数」，不是探测次数。
        failure_days = prior_days
    else:
        failure_days = min(prior_days + 1, 3650)
    return {
        'successRate': 1.0 if ok else 0.0,
        'avgLatencyMs': int(latency_ms) if ok else None,
        'checkedAt': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'failureDays': failure_days,
    }


# 站点可达但采集不到内容的已知原因（与网络状态无关）：# - huangdou：AES-CBC + HMAC 加密 POST，mock host 无法生成有效密文
# - jinpai：API 要求 md5+sha1 双重签名，无签名返回 code 122012
# 这些不是模块 bug，是站点防护；真实 App 内有完整签名逻辑。
KNOWN_PROTECTED = {
    'huangdou': '加密接口（AES-CBC + HMAC），采集脚本无法生成有效密文',
    'jinpai': 'API 双重签名（md5 + sha1），无签名返回 code 122012',
}


# 主程序里仍硬编码、但还没做成模块的源（`audit_builtin_sources.py` 的待迁移项）。# 它们不在 modules/ 目录里，probe_modules 默认扫不到，单独列出来。
PENDING_BUILTIN = {
    'huangguo-video': 'huangguo.video',
    'huangguoai': 'huangguoai.io',
    'huangguo-main': 'huangguo.video',
    'yeguo': 'www.yeguo.tv',
    'dsd': 'www.dsdm.cc',
    'cloudfront': 'cloudfront.net',
}


def main() -> int:
    health_path = None
    for index, item in enumerate(sys.argv):
        if item == '--health-out' and index + 1 < len(sys.argv):
            health_path = pathlib.Path(sys.argv[index + 1])
    previous = {}
    if health_path and health_path.exists():
        try:
            previous = json.loads(health_path.read_text(encoding='utf-8'))
        except ValueError:
            previous = {}
    observed: dict[str, dict] = {}
    rows = []
    seen_ids: set[str] = set()
    for directory in sorted(MODULES.iterdir()):
        if not directory.is_dir():
            continue
        manifest = directory / 'manifest.json'
        if not manifest.exists():
            continue
        data = json.loads(manifest.read_text(encoding='utf-8'))
        hosts = data.get('hosts') or []
        if not hosts:
            rows.append({'id': directory.name, 'host': '', 'state': 'no-host', 'note': 'manifest 无 hosts'})
            continue
        host = hosts[0]
        state, note, latency = classify(host)
        if directory.name in KNOWN_PROTECTED:
            note += '；' + KNOWN_PROTECTED[directory.name]
        rows.append({'id': directory.name, 'host': host, 'state': state, 'note': note})
        observed[directory.name] = observe(state, latency, previous.get(directory.name))
        seen_ids.add(directory.name)

    # 待迁移的内置源：没有模块目录，单独探测站点可达性
    for module_id, host in PENDING_BUILTIN.items():
        if module_id in seen_ids:
            continue
        state, note, _ = classify(host)
        rows.append({
            'id': module_id + '（待迁移）',
            'host': host,
            'state': state,
            'note': note + '；主程序仍有硬编码，未建模块',
        })

    if '--json' in sys.argv:
        print(json.dumps(rows, ensure_ascii=False, indent=2))
    else:
        print(f'{"模块":20} {"状态":10} {"主域":30} 说明')
        for row in rows:
            print(f'{row["id"]:20} {row["state"]:10} {row["host"]:30} {row["note"]}')
        counts: dict[str, int] = {}
        for row in rows:
            counts[row['state']] = counts.get(row['state'], 0) + 1
        print()
        print('汇总：' + '  '.join(f'{k} {v}' for k, v in sorted(counts.items())))

    if health_path:
        health_path.parent.mkdir(parents=True, exist_ok=True)
        health_path.write_text(json.dumps(observed, ensure_ascii=False, indent=2, sort_keys=True) + '\n', encoding='utf-8')
        if '--json' not in sys.argv:
            verdicts = {k: registry_health.verdict_for(v['successRate'], v['failureDays'])
                        for k, v in observed.items()}
            retired = [k for k, v in verdicts.items() if v == 'retired_suggested']
            degraded = [k for k, v in verdicts.items() if v == 'degraded']
            print(f'观测已写入 {health_path}：建议下架 {len(retired)} 个，降级 {len(degraded)} 个')
    return 0


if __name__ == '__main__':
    sys.exit(main())
