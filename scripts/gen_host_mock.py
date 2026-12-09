#!/usr/bin/env python3
"""从 Go 的 host 注册表生成 JS mock，供契约测试使用。

模块依赖宿主注入的 `host` 对象，能力集在 `native/core/module_host.go` 与
`module_compat.go` 里注册。测试环境手写 mock 一定会漏（漏一个模块就抛
`host.xxx is not a function`，看起来像模块 bug，实际是测试环境不全）。

做法：扫两个 Go 文件里 `"name": func` 形式的注册名，逐个生成桩实现。
返回类型按能力类别决定：
- 编解码 / 哈希：给真实 Node 实现（测试要验签名逻辑）
- 网络：一律 404（本套测试的前提是站点不可用）
- 存储：内存 Map
- 其余：返回入参或空值

用法：python3 scripts/gen_host_mock.py > test/modules/host_mock.mjs
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = [ROOT / 'native/core/module_host.go', ROOT / 'native/core/module_compat.go']
PATTERN = re.compile(r'^\s+"([a-zA-Z][a-zA-Z0-9]*)":\s*func', re.MULTILINE)

# 有真实实现的：名字 → JS 表达式（参数名固定为 args）
REAL: dict[str, str] = {
    'md5': "(data) => crypto.createHash('md5').update(String(data), 'utf8').digest('hex')",
    'sha1': "(data) => crypto.createHash('sha1').update(String(data), 'utf8').digest('hex')",
    'sha256': "(data) => crypto.createHash('sha256').update(String(data), 'utf8').digest('hex')",
    'hmacSha256': "(key, data) => crypto.createHmac('sha256', String(key)).update(String(data)).digest('hex')",
    'hkdfSha256': "() => Buffer.alloc(32, 2).toString('hex')",
    'base64Encode': "(data) => Buffer.from(String(data), 'utf8').toString('base64')",
    'base64Decode': "(data) => Buffer.from(String(data), 'base64').toString('utf8')",
    'hexEncode': "(data) => Buffer.from(String(data), 'utf8').toString('hex')",
    'hexDecode': "(data) => Buffer.from(String(data), 'hex').toString('utf8')",
    'utf8': "(data) => Array.from(Buffer.from(String(data), 'utf8'))",
    'utf8Encode': "(data) => Array.from(Buffer.from(String(data), 'utf8'))",
    'utf8Decode': "(data) => Buffer.from(Array.from(data ?? []), 'utf8')",
    'bytes': "(data) => Array.from(Buffer.from(String(data ?? ''), 'utf8'))",
    'toLowerCase': "(data) => String(data).toLowerCase()",
    'randomBytes': "(size) => Array.from(Buffer.alloc(size ?? 16, 1))",
    'resolveUrl': "(base, rel) => { try { return new URL(rel, base).href; } catch { return ''; } }",
    'parseUrl': (
        "(url) => { try { const u = new URL(url); return { scheme: u.protocol.replace(':', ''), "
        "host: u.hostname, port: u.port, path: u.pathname, query: u.search }; } catch { return null; } }"
    ),
    'gzip': "(data) => data",
    'gunzip': "(data) => data",
    'aesCbcEncrypt': "(key, iv, data) => data",
    'aesCbcDecrypt': "(key, iv, data) => data",
    'aesGcmSeal': "(key, iv, data) => data",
    'aesGcmOpen': "(key, iv, data) => data",
    'ecdhP256KeyPair': "() => ({ privateKey: '', publicKey: '' })",
    'ecdhP256': "() => ''",
    'exclusive': "(_key, body) => body()",
    'sleep': "() => {}",
    'log': "() => {}",
    'coverAllowed': "() => true",
    'resolveDNS': "() => []",
    'parseHtml': "() => null",
    'preferredSite': "() => ''",
    'prepareWebMedia': "(task) => task",
    'finishMedia': "(task) => task",
    'preserveIntegers': "(value) => value",
    'loadState': "() => store.get('__state') ?? ''",
    'saveState': "(value) => { store.set('__state', value); }",
    'storageGet': "(key) => store.get(key) ?? ''",
    'storageSet': "(key, value) => { store.set(key, value); }",
    'storageDelete': "(key) => { store.delete(key); }",
    'cacheGet': "(key) => store.get(key) ?? ''",
    'cacheSet': "(key, value) => { store.set(key, value); }",
    'fetch': "() => NOT_FOUND",
    'fetchText': "() => NOT_FOUND",
    'fetchPlaylist': "() => NOT_FOUND",
}

# 由模块 id 决定的：dramaId / chapterId / source
DERIVED = {'dramaId', 'chapterId', 'source'}


def main() -> int:
    names: set[str] = set()
    for path in SOURCES:
        names.update(PATTERN.findall(path.read_text(encoding='utf-8')))
    names -= DERIVED

    missing = sorted(names - set(REAL))
    lines = [
        '/**',
        ' * 由 `scripts/gen_host_mock.py` 生成，不要手改。',
        ' *',
        ' * 能力集取自 `native/core/module_host.go` 与 `module_compat.go` 的注册名，',
        ' * 共 %d 项。手写 mock 一定会漏，漏一个就让模块抛 `host.xxx is not a function`，' % len(names),
        ' * 看起来像模块缺陷，实际是测试环境不全。',
        ' */',
        "import crypto from 'node:crypto';",
        '',
        'export const NOT_FOUND = { status: 404, body: \'\', headers: {} };',
        '',
        'export function makeHost(source) {',
        '  const store = new Map();',
        '  return {',
        '    source,',
        "    dramaId: (id) => `${source}:${id}`,",
        "    chapterId: (sid, vid) => `${source}:${sid}:${vid}`,",
    ]
    for name in sorted(names):
        lines.append(f'    {name}: {REAL[name]},')
    lines += [
        '  };',
        '}',
        '',
        'export const hostCapabilityNames = [',
    ]
    for name in sorted(names):
        lines.append(f"  '{name}',")
    lines += ['];', '']
    sys.stdout.write('\n'.join(lines))
    if missing:
        sys.stderr.write(f'未覆盖：{missing}\n')
    return 0


if __name__ == '__main__':
    sys.exit(main())
