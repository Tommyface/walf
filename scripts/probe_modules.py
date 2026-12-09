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


def http(host: str, path: str = '/') -> tuple[int, int, str]:
    """返回 (状态码, 字节数, 前 120 字节)。"""
    try:
        result = subprocess.run(
            [
                'curl', '-sS', '-L', '--max-time', '12',
                '-A', UA, '-o', '/tmp/probe.body', '-w', '%{http_code}',
                f'https://{host}{path}',
            ],
            capture_output=True, text=True, timeout=20,
        )
        code = int(result.stdout.strip() or 0)
        body = pathlib.Path('/tmp/probe.body').read_text(errors='ignore') if pathlib.Path('/tmp/probe.body').exists() else ''
        return code, len(body), body[:120]
    except (subprocess.TimeoutExpired, ValueError):
        return 0, 0, ''


def classify(host: str) -> tuple[str, str]:
    if not dns_ok(host):
        return 'no-dns', 'DNS 解析失败'
    code, size, head = http(host)
    if code == 0:
        return 'blocked', 'DNS 可解析但 TCP 连不上（网络层阻断）'
    if code in (401, 403):
        return 'rejected', f'站点拒绝（HTTP {code}）'
    if code in (301, 302, 307, 308):
        return 'redirect', f'根路径重定向（HTTP {code}）'
    if '签名' in head or '"code":122' in head:
        return 'signed', '要求签名，无签名返回业务错误'
    if code == 200 and size > 500:
        return 'ok', f'正常（{size} 字节）'
    if code == 200:
        return 'thin', f'200 但内容过少（{size} 字节）'
    return 'unknown', f'HTTP {code}'


# 站点可达但采集不到内容的已知原因（与网络状态无关）：
# - huangdou：AES-CBC + HMAC 加密 POST，mock host 无法生成有效密文
# - jinpai：API 要求 md5+sha1 双重签名，无签名返回 code 122012
# 这些不是模块 bug，是站点防护；真实 App 内有完整签名逻辑。
KNOWN_PROTECTED = {
    'huangdou': '加密接口（AES-CBC + HMAC），采集脚本无法生成有效密文',
    'jinpai': 'API 双重签名（md5 + sha1），无签名返回 code 122012',
}


# 主程序里仍硬编码、但还没做成模块的源（`audit_builtin_sources.py` 的待迁移项）。
# 它们不在 modules/ 目录里，probe_modules 默认扫不到，单独列出来。
PENDING_BUILTIN = {
    'huangguo-video': 'huangguo.video',
    'huangguoai': 'huangguoai.io',
    'huangguo-main': 'huangguo.video',
    'yeguo': 'www.yeguo.tv',
    'dsd': 'www.dsdm.cc',
    'cloudfront': 'cloudfront.net',
}


def main() -> int:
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
        state, note = classify(host)
        if directory.name in KNOWN_PROTECTED:
            note += '；' + KNOWN_PROTECTED[directory.name]
        rows.append({'id': directory.name, 'host': host, 'state': state, 'note': note})
        seen_ids.add(directory.name)

    # 待迁移的内置源：没有模块目录，单独探测站点可达性
    for module_id, host in PENDING_BUILTIN.items():
        if module_id in seen_ids:
            continue
        state, note = classify(host)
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
    return 0


if __name__ == '__main__':
    sys.exit(main())
