import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import { makeHost } from '../host_mock.mjs';
import { moduleMainPath } from '../modules_root.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const read = (name) => readFileSync(join(here, 'fixtures', name), 'utf8');
const baseline = JSON.parse(read('baseline.json'));

/**
 * 内容级断言：样本是真实站点响应（2026-12-09T09:44:43.638Z 抓取）。
 *
 * 条数锁下界不锁等值：站点每天更新，写死条数明天就挂。
 * 下界取 baseline 的 60%，既能发现「解析器坏了返回 0 条」，
 * 又不会被正常的内容波动误伤。
 */
function load() {
  const source = readFileSync(
    moduleMainPath('huangguo-selected'),
    'utf8',
  );
  const files = Object.fromEntries(
    ['catalog', 'search']
      .map((name) => [name, ['html', 'json'].find((ext) => {
        try { read(`${name}.${ext}`); return true; } catch { return false; }
      })])
      .filter(([, ext]) => ext)
      .map(([name, ext]) => [name, read(`${name}.${ext}`)]),
  );
  const sandbox = {
    module: { exports: {} },
    host: makeHost('huangguo-selected'),
    console, Promise, JSON, Math, Date, String, Number, Boolean,
    Array, Object, RegExp, Error, encodeURIComponent, decodeURIComponent,
    parseInt, parseFloat, isNaN, setTimeout, clearTimeout,
  };
  sandbox.exports = sandbox.module.exports;
  sandbox.globalThis = sandbox;
  // 所有请求都返回首页样本：真实抓取时首页往往就是列表页。
  const body = files.catalog ?? '';
  sandbox.host.fetch = () => ({ status: 200, body, headers: {} });
  sandbox.host.fetchText = () => body;
  sandbox.host.fetchPlaylist = () => ({ status: 200, body, headers: {} });
  vm.createContext(sandbox);
  vm.runInContext(source, sandbox, { filename: 'huangguo-selected/main.js' });
  return sandbox.module.exports;
}

const expected = baseline.catalog?.items ?? 0;
const mod = load();

test('catalogPage 解析条数不低于基线的 60%', async () => {
  const page = await mod.catalogPage(1, '');
  const floor = Math.floor(expected * 0.6);
  assert.ok(
    page.items.length >= floor,
    `期望 ≥${floor} 条（基线 ${expected}），实得 ${page.items.length}`,
  );
});

test('每条 id 带 <source>: 前缀，标题非空', async () => {
  const page = await mod.catalogPage(1, '');
  for (const item of page.items) {
    assert.ok(item.id.startsWith('huangguo-selected:'), `id 缺前缀: ${item.id}`);
    assert.ok(item.title.trim().length > 0, 'title 不能为空');
  }
});

test('封面是 http(s) 地址或空', async () => {
  const page = await mod.catalogPage(1, '');
  for (const item of page.items) {
    const cover = String(item.cover ?? '');
    if (cover.length > 0) {
      assert.match(cover, /^https?:\/\//, `封面格式异常: ${cover}`);
    }
  }
});
