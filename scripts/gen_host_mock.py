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
SOURCES = {
    ROOT / 'native/core/module_host.go': 'members := map[string]any{',
    ROOT / 'native/core/module_compat.go': 'return map[string]any{',
    # 后续补齐的能力单独放在 module_host_ext.go，扫描范围必须跟上：
    # 少扫一个文件，mock 里就少这一批能力，模块测试会抛
    # 「host.xxx is not a function」——看起来像模块缺陷，实际是测试环境不全。
    ROOT / 'native/core/module_host_ext.go': 'return map[string]any{',
}
PATTERN = re.compile(r'^\s*"([a-zA-Z][a-zA-Z0-9]*)":\s*')


def top_level_keys(path: pathlib.Path, marker: str) -> list[str]:
    """只取注册表顶层的键。

    之前用全文正则扫 `"name": func`，命名空间里的子键（parse.json / parse.all）
    会被误当成顶层能力，生成的 mock 里就多出几个 Go 侧根本不存在的 host.json。
    这里按大括号配对只收 depth==1 的行，并且跳过字符串与反引号内容。
    """
    text = path.read_text(encoding='utf-8')
    start = text.index(marker) + len(marker)
    depth = 1
    quote = ''
    keys: list[str] = []
    line: list[str] = []
    # 行首深度：一行里的 `{` 会把深度推到 2，但那仍是顶层条目，
    # 所以判定用的是行首深度而不是行尾深度。
    line_depth = depth

    def flush(line_depth: int) -> None:
        if line_depth == 1 and line:
            match = PATTERN.match(''.join(line))
            if match:
                keys.append(match.group(1))

    for char in text[start:]:
        if quote:
            line.append(char)
            if char == quote:
                quote = ''
            continue
        if char in '"\'`':
            quote = char
            line.append(char)
            continue
        if char == '\n':
            flush(line_depth)
            line = []
            line_depth = depth
            continue
        if char in '{[(':
            depth += 1
        elif char in '}])':
            depth -= 1
            if depth == 0:
                flush(line_depth)
                break
        line.append(char)
    return keys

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
    'setDynamicHosts': "() => {}",
    'dynamicHosts': "() => []",
    'discoveredHosts': "() => []",
    'reportDiscoveredHosts': "() => {}",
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
    # select / selectRule 由 Go 侧的 goquery 真解析，Node 测试环境没有等价库。
    # 桩按原语返回类型正确的空值：契约测试只验「模块调了宿主能力不抛
    # host.xxx is not a function」，不在这里假装解析 HTML。
    'select': (
        "(htmlText, selector, primitive, arg) => {"
        " const p = String(primitive ?? 'text');"
        " if (p === 'texts' || p === 'attrs') return [];"
        " if (p === 'count') return 0;"
        " if (p === 'exists') return false;"
        " return '';"
        " }"
    ),
    'selectRule': "(htmlText, ruleName) => ''",
    # 目录上下文与站点策略：桩返回「最保守」的值。
    # catalogContext 给空动作而不是抛错——模块拿它做分支，抛错会让整条
    # 链路挂在一次调试用的查询上。
    'catalogContext': "() => ({ action: '', page: 0, category: '', query: '', sourceId: '', aggregate: false, groupId: '' })",
    'isKnown': "() => false",
    'reportProgress': "() => {}",
    # reserve 桩恒返回可发：测试环境不模拟退避，模块走的是「正常放行」分支。
    'reserve': "(request) => ({ ok: true, host: '', lane: String(request?.lane ?? ''), waitMs: 0 })",
    # resolveRedirects 桩把入参原样当最终地址，链只有一跳。
    'resolveRedirects': "(url) => ({ final: String(url), chain: [String(url)], status: 0 })",
    'retries': "() => 2",
    'maxPages': "() => 50",
}

# 由模块 id 决定的：dramaId / chapterId / source
DERIVED = {'dramaId', 'chapterId', 'source'}

# 命名空间：Go 侧把同类能力聚成一个对象（host.parse / host.crypto）。
# 注册名是对象本身而不是 func，正则扫不到，所以在这里单独声明。
# 实现口径与扁平版本保持一致（哈希返回十六进制串，加解密原样返回）。
NAMESPACES: dict[str, str] = {
    'parse': """{
      json: (text) => JSON.parse(String(text)),
      match: (input, pattern) => {
        const found = new RegExp(pattern).exec(String(input));
        return found ? found[0] : '';
      },
      all: (input, pattern) => String(input).match(new RegExp(pattern, 'g')) ?? [],
      text: (input) =>
        String(input)
          .replace(/<[^>]*>/g, ' ')
          .replace(/&amp;/g, '&')
          .replace(/&lt;/g, '<')
          .replace(/&gt;/g, '>')
          .trim(),
    }""",
    'crypto': """{
      md5: (data) => crypto.createHash('md5').update(String(data), 'utf8').digest('hex'),
      sha1: (data) => crypto.createHash('sha1').update(String(data), 'utf8').digest('hex'),
      sha256: (data) => crypto.createHash('sha256').update(String(data), 'utf8').digest('hex'),
      hmacSha256: (key, data) =>
        crypto.createHmac('sha256', String(key)).update(String(data)).digest('hex'),
      hkdfSha256: () => Buffer.alloc(32, 2).toString('hex'),
      randomBytes: (size) => Array.from(Buffer.alloc(size ?? 16, 1)),
      aesCbcEncrypt: (key, iv, data) => data,
      aesCbcDecrypt: (key, iv, data) => data,
      aesGcmSeal: (key, iv, data) => data,
      aesGcmOpen: (key, iv, data) => data,
      ecdhP256KeyPair: () => ({ privateKey: '', publicKey: '' }),
      ecdhP256: () => '',
    }""",
    'console': """{
      log: () => {},
    }""",
}

# 值是命名空间对象而不是 func 的顶层键：不算「扁平能力」，只作为命名空间注入。
NAMESPACE_ONLY = {'console'}


def main() -> int:
    names: set[str] = set()
    for path, marker in SOURCES.items():
        names.update(top_level_keys(path, marker))
    names -= DERIVED
    names -= NAMESPACE_ONLY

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
    for name in sorted(NAMESPACES):
        lines.append(f'    {name}: {NAMESPACES[name]},')
    lines += [
        '  };',
        '}',
        '',
        'export const hostCapabilityNames = [',
    ]
    for name in sorted(names | set(NAMESPACES)):
        lines.append(f"  '{name}',")
    lines += ['];', '']
    sys.stdout.write('\n'.join(lines))
    if missing:
        sys.stderr.write(f'未覆盖：{missing}\n')
    return 0


if __name__ == '__main__':
    sys.exit(main())
