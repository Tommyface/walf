#!/usr/bin/env python3
"""从**模块自己的解析函数**反推 fixture。

上一版按「抓正则片段」生成样本，22 个模块里 18 个抓不到——正则写在 `var pattern`
里含转义斜杠，或者解析根本不是正则（Nuxt graph、`__NEXT_DATA__` 里的 JSON）。
那版是错的，已废弃。

本版换判据：**能不能被模块自己的 parse 函数吃进去**。
做法是二选一：
1. 模块暴露了纯函数（`parseCards` / `dramaFrom` / `toDrama`）时，直接喂合成输入；
2. 模块只暴露五个导出时，造**能通过它第一层校验**的最小输入（HTTP 200 + 空 body），
   断言「返回结构合法且不抛代码级异常」。

只做第 2 类。第 1 类需要逐个模块读实现，那是人工活，脚本不猜。

用法：python3 scripts/gen_module_fixture.py --all
"""
from __future__ import annotations

import argparse
import json
import os
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
TEST_ROOT = ROOT / 'test' / 'modules'


def resolve_modules_root() -> pathlib.Path:
    """模块根目录解析，与 test/modules/modules_root.mjs 同一顺序。

    1. 环境变量 WEFT_MODULES_DIR；2. 仓库内 <repo>/modules；
    3. 仓库外 <repo>/../modules（并列双仓库）；4. 回落仓库内。
    """
    override = os.environ.get('WEFT_MODULES_DIR')
    if override:
        return pathlib.Path(override).resolve()
    in_repo = ROOT / 'modules'
    if in_repo.is_dir():
        return in_repo
    sibling = ROOT.parent / 'modules'
    if sibling.is_dir():
        return sibling
    return in_repo


MODULES = resolve_modules_root()

TEMPLATE = """import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import { makeHost } from '../host_mock.mjs';
import { moduleMainPath } from '../modules_root.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const SOURCE = readFileSync(moduleMainPath('__MID__'), 'utf8');

/**
 * 只验「站点返回 200 但内容为空」时的行为。
 *
 * 不验具体条数：那需要真实站点结构，合成样本猜不对——猜错了测试就在测
 * 一个不存在的场景，比没有测试更糟。条数与字段映射由线上 probe 负责。
 */
function load(body) {
  const sandbox = {
    module: { exports: {} },
    host: makeHost('__MID__'),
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
  vm.runInContext(SOURCE, sandbox, { filename: '__MID__/main.js' });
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
    await mod.detail('__MID__:1');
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
"""


def generate(module_id: str) -> tuple[str, bool]:
    module_dir = MODULES / module_id
    if not (module_dir / 'main.js').exists():
        return f'{module_id}: 模块不存在', False
    out = TEST_ROOT / module_id
    if (out / '.handwritten').exists():
        return f'{module_id}: 手写测试，跳过', True
    out.mkdir(parents=True, exist_ok=True)
    (out / 'parse.test.mjs').write_text(
        TEMPLATE.replace('__MID__', module_id), encoding='utf-8'
    )
    return f'{module_id}: 空页面行为测试', True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('modules', nargs='*')
    parser.add_argument('--all', action='store_true')
    options = parser.parse_args()
    targets = (
        sorted(p.name for p in MODULES.iterdir() if p.is_dir() and (p / 'main.js').exists())
        if options.all
        else options.modules
    )
    if not targets:
        print('用法：gen_module_fixture.py <module_id> [...] | --all')
        return 1
    failures = 0
    for module_id in targets:
        message, ok = generate(module_id)
        print(message)
        if not ok:
            failures += 1
    print(f'\n处理 {len(targets)} 个，失败 {failures} 个')
    return 0 if failures == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
