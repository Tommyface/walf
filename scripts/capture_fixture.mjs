#!/usr/bin/env node
/**
 * 抓真实站点响应，跑模块解析，产出 fixture 与断言基线。
 *
 * 与 `gen_module_fixture.py` 的分工：那个生成合成样本，只能验「不崩」；
 * 这个抓真实响应，能锁「解析出多少条、id 前缀对不对、封面域对不对」。
 *
 * 只抓三个入口：首页（catalogPage）、搜索页、详情页。播放页跳过——
 * 它常需要签名或 cookie，抓下来也跑不通，验了反而误导。
 *
 * 用法：node scripts/capture_fixture.mjs <module_id> [<module_id> ...]
 * 输出：test/modules/<id>/fixtures/{catalog,search,detail}.{html,json}
 *       test/modules/<id>/fixtures/baseline.json（条数与首条字段）
 */
import { mkdirSync, writeFileSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import { makeHost } from '../test/modules/host_mock.mjs';
import { modulesRoot } from '../test/modules/modules_root.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const repo = join(here, '..');
const testRoot = join(repo, 'test', 'modules');

const UA =
  'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

async function grab(url) {
  try {
    const response = await fetch(url, {
      headers: { 'user-agent': UA, accept: '*/*' },
      // 显式跟随重定向：`jinpai` 的站点根返回 307，不跟就永远拿不到内容。
      redirect: 'follow',
      signal: AbortSignal.timeout(15000),
    });
    const body = await response.text();
    return { status: response.status, body };
  } catch (error) {
    return { status: 0, body: '', error: String(error) };
  }
}

/** 在沙箱里跑模块，fetch 走真实网络。 */
function loadLive(moduleId) {
  const source = readFileSync(join(modulesRoot, moduleId, 'main.js'), 'utf8');
  const sandbox = {
    module: { exports: {} },
    host: makeHost(moduleId),
    console, Promise, JSON, Math, Date, String, Number, Boolean,
    Array, Object, RegExp, Error, encodeURIComponent, decodeURIComponent,
    parseInt, parseFloat, isNaN, setTimeout, clearTimeout,
  };
  sandbox.exports = sandbox.module.exports;
  sandbox.globalThis = sandbox;
  const seen = new Map();
  const record = (url) => {
    const key = String(url);
    if (!seen.has(key)) seen.set(key, grab(key));
    return seen.get(key);
  };
  // 同步 fetch：模块是同步写法，只能先同步等待——用 Atomics 不现实，
  // 所以改成「先预抓，再同步返回缓存」的两段式。
  sandbox.host.fetch = (input) => {
    const url = typeof input === 'string' ? input : input?.url ?? '';
    const hit = sandbox.__cache?.get(url);
    if (hit) return hit;
    return { status: 0, body: '' };
  };
  sandbox.host.fetchText = (url) => {
    const hit = sandbox.__cache?.get(url);
    return hit ? hit.body : '';
  };
  sandbox.host.fetchPlaylist = sandbox.host.fetch;
  vm.createContext(sandbox);
  vm.runInContext(source, sandbox, { filename: `${moduleId}/main.js` });
  return { mod: sandbox.module.exports, sandbox };
}

/** 预抓：先猜模块会请求哪些 URL，一次抓完塞进缓存。 */
async function prefetch(moduleId, urls) {
  const cache = new Map();
  await Promise.all(
    urls.map(async (url) => {
      cache.set(url, await grab(url));
    }),
  );
  return cache;
}

/** 第一遍：把模块请求的 URL 全记下来，响应给空。 */
async function discover(moduleId, call) {
  const { mod, sandbox } = loadLive(moduleId);
  const wanted = new Set();
  sandbox.host.fetch = (input) => {
    const url = typeof input === 'string' ? input : input?.url ?? '';
    if (url) wanted.add(url);
    return { status: 200, body: '', headers: {} };
  };
  sandbox.host.fetchText = (url) => {
    if (url) wanted.add(url);
    return '';
  };
  sandbox.host.fetchPlaylist = sandbox.host.fetch;
  try {
    await call(mod);
  } catch {
    // 空响应下模块报错是预期内的，URL 已经记到了。
  }
  return [...wanted];
}

async function capture(moduleId) {
  const manifest = JSON.parse(
    readFileSync(join(modulesRoot, moduleId, 'manifest.json'), 'utf8'),
  );
  const site = `https://${manifest.hosts[0]}`;
  const outDir = join(testRoot, moduleId, 'fixtures');
  mkdirSync(outDir, { recursive: true });

  // 第一遍：探出模块会请求哪些 URL（它自己拼路径，猜不出来）。
  const discovered = new Set([site + '/', site]);
  for (const call of [
    (m) => m.catalogPage(1, ''),
    (m) => m.search(1, '总裁'),
  ]) {
    for (const url of await discover(moduleId, call)) discovered.add(url);
  }
  // 详情页要一个真实 id：先跑一次首页拿首条。
  const { mod: probe, sandbox: probeBox } = loadLive(moduleId);
  const warm = new Map();
  await Promise.all([...discovered].map(async (u) => warm.set(u, await grab(u))));
  probeBox.__cache = warm;
  let firstId = null;
  try {
    const page = await probe.catalogPage(1, '');
    firstId = page.items?.[0]?.id ?? null;
  } catch {}
  if (firstId) {
    for (const url of await discover(moduleId, (m) => m.detail(firstId))) {
      discovered.add(url);
    }
  }

  const cache = new Map();
  await Promise.all([...discovered].map(async (u) => cache.set(u, await grab(u))));
  const { mod, sandbox } = loadLive(moduleId);
  sandbox.__cache = cache;

  const report = { module: moduleId, site, capturedAt: new Date().toISOString() };

  // 首页
  const home = [...cache.values()].find((r) => r.status === 200 && r.body.length > 500);
  if (home && home.status === 200) {
    const ext = home.body.trimStart().startsWith('{') ? 'json' : 'html';
    writeFileSync(join(outDir, `catalog.${ext}`), home.body);
    report.catalog = { status: home.status, bytes: home.body.length, ext };
    try {
      const page = await mod.catalogPage(1, '');
      report.catalog.items = page.items.length;
      report.catalog.hasMore = page.hasMore;
      if (page.items[0]) {
        report.catalog.first = {
          id: page.items[0].id,
          title: page.items[0].title,
          cover: String(page.items[0].cover ?? '').slice(0, 60),
        };
      }
    } catch (error) {
      report.catalog.error = String(error?.message ?? error);
    }
  } else {
    report.catalog = { status: home?.status ?? 0, skipped: true };
  }

  // 搜索
  const search = [...cache.entries()]
    .filter(([u]) => /search|wd=|keyword|\/so\//i.test(u))
    .map(([, r]) => r)
    .find((r) => r.status === 200 && r.body.length > 200);
  if (search && search.status === 200) {
    const ext = search.body.trimStart().startsWith('{') ? 'json' : 'html';
    writeFileSync(join(outDir, `search.${ext}`), search.body);
    report.search = { status: search.status, bytes: search.body.length, ext };
    try {
      const result = await mod.search(1, '总裁');
      report.search.items = result.items.length;
    } catch (error) {
      report.search.error = String(error?.message ?? error);
    }
  } else {
    report.search = { status: search?.status ?? 0, skipped: true };
  }

  // 把所有 200 响应存成 pages.json：测试按 URL 分发，
  // 而不是「所有请求都返回首页」——那样多页模块（hema / hongguo）会解析出 0 条。
  const pages = {};
  for (const [url, response] of cache) {
    if (response.status === 200 && response.body.length > 200) {
      pages[url] = response.body;
    }
  }
  writeFileSync(join(outDir, 'pages.json'), JSON.stringify(pages) + '\n');
  report.pages = Object.keys(pages).length;

  writeFileSync(
    join(outDir, 'baseline.json'),
    JSON.stringify(report, null, 2) + '\n',
  );
  return report;
}

const ids = process.argv.slice(2);
if (ids.length === 0) {
  console.error('用法：node scripts/capture_fixture.mjs <module_id> ...');
  process.exit(1);
}
for (const id of ids) {
  try {
    const report = await capture(id);
    const catalog = report.catalog ?? {};
    const search = report.search ?? {};
    console.log(
      `${id.padEnd(18)} catalog ${String(catalog.status).padEnd(4)} ` +
        `${String(catalog.items ?? '-').padEnd(4)} 条   search ` +
        `${String(search.status).padEnd(4)} ${search.items ?? '-'} 条`,
    );
  } catch (error) {
    console.log(`${id.padEnd(18)} 失败：${error?.message ?? error}`);
  }
}
