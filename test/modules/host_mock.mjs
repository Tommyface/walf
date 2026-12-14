/**
 * 由 `scripts/gen_host_mock.py` 生成，不要手改。
 *
 * 能力集取自 `native/core/module_host.go` 与 `module_compat.go` 的注册名，
 * 共 51 项。手写 mock 一定会漏，漏一个就让模块抛 `host.xxx is not a function`，
 * 看起来像模块缺陷，实际是测试环境不全。
 */
import crypto from 'node:crypto';

export const NOT_FOUND = { status: 404, body: '', headers: {} };

export function makeHost(source) {
  const store = new Map();
  return {
    source,
    dramaId: (id) => `${source}:${id}`,
    chapterId: (sid, vid) => `${source}:${sid}:${vid}`,
    aesCbcDecrypt: (key, iv, data) => data,
    aesCbcEncrypt: (key, iv, data) => data,
    aesGcmOpen: (key, iv, data) => data,
    aesGcmSeal: (key, iv, data) => data,
    base64Decode: (data) => Buffer.from(String(data), 'base64').toString('utf8'),
    base64Encode: (data) => Buffer.from(String(data), 'utf8').toString('base64'),
    bytes: (data) => Array.from(Buffer.from(String(data ?? ''), 'utf8')),
    cacheGet: (key) => store.get(key) ?? '',
    cacheSet: (key, value) => { store.set(key, value); },
    coverAllowed: () => true,
    discoveredHosts: () => [],
    dynamicHosts: () => [],
    ecdhP256: () => '',
    ecdhP256KeyPair: () => ({ privateKey: '', publicKey: '' }),
    exclusive: (_key, body) => body(),
    fetch: () => NOT_FOUND,
    fetchPlaylist: () => NOT_FOUND,
    fetchText: () => NOT_FOUND,
    finishMedia: (task) => task,
    gunzip: (data) => data,
    gzip: (data) => data,
    hexDecode: (data) => Buffer.from(String(data), 'hex').toString('utf8'),
    hexEncode: (data) => Buffer.from(String(data), 'utf8').toString('hex'),
    hkdfSha256: () => Buffer.alloc(32, 2).toString('hex'),
    hmacSha256: (key, data) => crypto.createHmac('sha256', String(key)).update(String(data)).digest('hex'),
    loadState: () => store.get('__state') ?? '',
    log: () => {},
    md5: (data) => crypto.createHash('md5').update(String(data), 'utf8').digest('hex'),
    parseHtml: () => null,
    parseUrl: (url) => { try { const u = new URL(url); return { scheme: u.protocol.replace(':', ''), host: u.hostname, port: u.port, path: u.pathname, query: u.search }; } catch { return null; } },
    preferredSite: () => '',
    prepareWebMedia: (task) => task,
    preserveIntegers: (value) => value,
    randomBytes: (size) => Array.from(Buffer.alloc(size ?? 16, 1)),
    reportDiscoveredHosts: () => {},
    resolveDNS: () => [],
    resolveUrl: (base, rel) => { try { return new URL(rel, base).href; } catch { return ''; } },
    saveState: (value) => { store.set('__state', value); },
    select: (htmlText, selector, primitive, arg) => { const p = String(primitive ?? 'text'); if (p === 'texts' || p === 'attrs') return []; if (p === 'count') return 0; if (p === 'exists') return false; return ''; },
    selectRule: (htmlText, ruleName) => '',
    setDynamicHosts: () => {},
    sha1: (data) => crypto.createHash('sha1').update(String(data), 'utf8').digest('hex'),
    sha256: (data) => crypto.createHash('sha256').update(String(data), 'utf8').digest('hex'),
    sleep: () => {},
    storageDelete: (key) => { store.delete(key); },
    storageGet: (key) => store.get(key) ?? '',
    storageSet: (key, value) => { store.set(key, value); },
    toLowerCase: (data) => String(data).toLowerCase(),
    utf8: (data) => Array.from(Buffer.from(String(data), 'utf8')),
    utf8Decode: (data) => Buffer.from(Array.from(data ?? []), 'utf8'),
    utf8Encode: (data) => Array.from(Buffer.from(String(data), 'utf8')),
    console: {
      log: () => {},
    },
    crypto: {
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
    },
    parse: {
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
    },
  };
}

export const hostCapabilityNames = [
  'aesCbcDecrypt',
  'aesCbcEncrypt',
  'aesGcmOpen',
  'aesGcmSeal',
  'base64Decode',
  'base64Encode',
  'bytes',
  'cacheGet',
  'cacheSet',
  'console',
  'coverAllowed',
  'crypto',
  'discoveredHosts',
  'dynamicHosts',
  'ecdhP256',
  'ecdhP256KeyPair',
  'exclusive',
  'fetch',
  'fetchPlaylist',
  'fetchText',
  'finishMedia',
  'gunzip',
  'gzip',
  'hexDecode',
  'hexEncode',
  'hkdfSha256',
  'hmacSha256',
  'loadState',
  'log',
  'md5',
  'parse',
  'parseHtml',
  'parseUrl',
  'preferredSite',
  'prepareWebMedia',
  'preserveIntegers',
  'randomBytes',
  'reportDiscoveredHosts',
  'resolveDNS',
  'resolveUrl',
  'saveState',
  'select',
  'selectRule',
  'setDynamicHosts',
  'sha1',
  'sha256',
  'sleep',
  'storageDelete',
  'storageGet',
  'storageSet',
  'toLowerCase',
  'utf8',
  'utf8Decode',
  'utf8Encode',
];
