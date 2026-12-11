import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import { makeHost } from '../host_mock.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const SOURCE = readFileSync(
  join(here, '..', '..', '..', '..', 'modules', '../modules/huangguo-video', 'main.js'),
  'utf8',
);

/**
 * 只验「站点返回 200 但内容为空」时的行为。
 *
 * 不验具体条数：那需要真实站点结构，合成样本猜不对——猜错了测试就在测
 * 一个不存在的场景，比没有测试更糟。条数与字段映射由线上 probe 负责。
 */
function load(body) {
  const sandbox = {
    module: { exports: {} },
    host: makeHost('../modules/huangguo-video'),
    console, Promise, JSON, Math, Date, String, Number, Boolean,
    Array, Object, RegExp, Error, encodeURIComponent, decodeURIComponent,
    parseInt, parseFloat, isNaN, setTimeout, clearTimeout,
  };
  sandbox.exports = sandbox.module.exports;
  sandbox.globalThis = sandbox;
  sandbox.host.fetch = () => ({ status: 200, body, headers: {} });
  sandbox.host.fetchText = () => body;
  sandbox.host.fetchPlaylist = () => ({ status: 200, body, headers: {} });
  vm.createContext(sandbox);
  vm.runInContext(SOURCE, sandbox, { filename: '../modules/huangguo-video/main.js' });
  return sandbox.module.exports;
}

/** 代码级异常（模块写错了）vs 站点级异常（这一轮没数据）。 */
function isCodeBug(error) {
  if (!(error instanceof Error)) return false;
  return [
    'is not a function',
    'is not defined',
    'Cannot read propert',
    'Cannot destructure',
  ].some((hint) => error.message.includes(hint));
}

const mod = load('');

test('categories 在空页面上仍返回非空列表', async () => {
  const list = await mod.categories();
  assert.ok(Array.isArray(list) && list.length > 0, 'categories 不能为空');
  const ids = list.map((c) => c.id);
  assert.equal(new Set(ids).size, ids.length, '分类 id 不能重复');
});

test('catalogPage 在空页面上返回合法空结构', async () => {
  try {
    const page = await mod.catalogPage(1, '');
    assert.ok(Array.isArray(page.items));
    assert.equal(typeof page.hasMore, 'boolean');
  } catch (error) {
    assert.ok(!isCodeBug(error), `代码级异常：${error?.message}`);
  }
});

test('detail 在空页面上不产生代码级异常', async () => {
  try {
    await mod.detail('../modules/huangguo-video:1');
  } catch (error) {
    assert.ok(!isCodeBug(error), `代码级异常：${error?.message}`);
  }
});

test('resolveMedia 缺参时不产生代码级异常', async () => {
  try {
    await mod.resolveMedia({ drama: {}, chapter: {} });
  } catch (error) {
    assert.ok(!isCodeBug(error), `代码级异常：${error?.message}`);
  }
});
