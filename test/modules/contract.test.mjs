/**
 * 站源模块契约测试（对全部已装模块跑一遍）。
 *
 * 只验「结构」不验「内容」：每个模块的站点逻辑不同，但五导出的签名、
 * 返回结构、id 前缀规则是统一的。内容正确性交给各模块自己的 parse.test.mjs。
 *
 * 模块是 goja 风格的 CommonJS：源码里写 `exports.catalogPage = ...`，
 * 依赖宿主注入的 `module` / `exports` / `host`。所以用 `node:vm` 建沙箱执行，
 * 而不是 ESM import——import 拿不到这类命名导出，且模块缓存会串 host。
 *
 * 站点一律 mock 成 404，验的是「站点挂了模块不能崩在代码层面」。
 *
 * 宿主（`app_aggregate.go` 的 `aggregateSourceItems`）对每个源单独 recover，
 * 任一源抛错只记进 `failed[src]`，其他源照常返回。所以模块**允许**抛异常——
 * 但异常必须是站点级错误（HTTP 404 / 登录失败 / 解析失败），
 * 不能是 `xxx is not a function` 这类代码 bug。前者只是这一轮没数据，
 * 后者说明模块本身写错了，任何站点状态下都会崩。
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, existsSync, statSync } from 'node:fs';
import { dirname, join, normalize, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import { makeHost } from './host_mock.mjs';
import { modulesRoot, exampleModuleRoot, exampleModuleIds } from './modules_root.mjs';

const here = dirname(fileURLToPath(import.meta.url));

/**
 * 待测模块清单：模块仓库里的站源 + 仓库自带的示例模块。
 *
 * 示例模块不在 modulesRoot 里，但同样必须过契约——否则「示例能跑」
 * 这件事没有任何测试在保证，而示例恰恰是新人抄的第一个模块。
 */
const targets = [
  ...(existsSync(modulesRoot)
    ? readdirSync(modulesRoot, { withFileTypes: true })
        .filter((entry) => entry.isDirectory())
        .map((entry) => entry.name)
        .filter((id) => existsSync(join(modulesRoot, id, 'main.js')))
        .sort()
        .map((id) => ({ id, root: modulesRoot, example: false }))
    : []),
  ...exampleModuleIds().map((id) => ({ id, root: exampleModuleRoot, example: true })),
];

/** 与宿主 module_assets.go 一致的内嵌媒体扩展名白名单。 */
const ASSET_EXTENSIONS = new Set([
  '.m3u8', '.ts', '.m4s', '.mp4', '.aac', '.m4a', '.mp3', '.key', '.vtt', '.webvtt',
]);

/** 读取某个模块的 manifest。 */
function readManifest(target) {
  return JSON.parse(readFileSync(join(target.root, target.id, 'manifest.json'), 'utf8'));
}

/**
 * 判断异常是否属于「代码 bug」而非「站点不可用」。
 *
 * 判据只认三种宿主一定能容忍的站点级错误，其余都算模块缺陷。
 */
function isSiteFailure(error) {
  if (!(error instanceof Error)) return false;
  if (error.message.length === 0) return false;
  const buggy = [
    'is not a function',
    'is not defined',
    'Cannot read propert',
    'Cannot destructure',
    'undefined is not',
    'null is not',
  ];
  return !buggy.some((hint) => error.message.includes(hint));
}

/** 在独立沙箱里执行模块源码，返回它的 exports。 */
function loadModule(target) {
  const source = readFileSync(join(target.root, target.id, 'main.js'), 'utf8');
  const sandbox = {
    module: { exports: {} },
    host: makeHost(target.id),
    console,
    setTimeout,
    clearTimeout,
    Promise,
    JSON,
    Math,
    Date,
    String,
    Number,
    Boolean,
    Array,
    Object,
    RegExp,
    Error,
    encodeURIComponent,
    decodeURIComponent,
    parseInt,
    parseFloat,
    isNaN,
  };
  sandbox.exports = sandbox.module.exports;
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(source, sandbox, { filename: `${target.id}/main.js` });
  return sandbox.module.exports;
}

test('至少有一个模块可测', () => {
  assert.ok(
    targets.length > 0,
    `模块目录为空，契约测试无从跑起（modulesRoot=${modulesRoot}；` +
      '可用 WEFT_MODULES_DIR 指向模块仓库）',
  );
});

for (const target of targets) {
  const { id } = target;
  test(`${id}：manifest 合法`, () => {
    const manifest = readManifest(target);
    assert.equal(manifest.id, id, 'manifest.id 必须与目录名一致');
    assert.ok(manifest.name?.length > 0, 'name 不能为空');
    assert.match(manifest.version, /^\d+\.\d+\.\d+$/, 'version 必须是 x.y.z');
    assert.equal(manifest.runtime, 'js');
    assert.ok([1, 2].includes(manifest.api), 'api 必须是 1 或 2');
    if (manifest.api === 2) {
      // api 2 的唯一差别是导出可以是 async：声明了就要真的能 await，
      // 否则宿主会按同步结果解析 Promise 对象，拿到一堆空字段。
      for (const name of ['categories', 'catalogPage', 'detail', 'resolveMedia']) {
        const source = readFileSync(join(target.root, id, 'main.js'), 'utf8');
        assert.match(
          source,
          new RegExp(`(async\\s+${name}\\s*\\(|${name}\\s*[:=]\\s*async)`),
          `api 2 模块的 ${name} 应声明为 async`,
        );
      }
    }
    assert.equal(typeof manifest.adult, 'boolean', 'adult 必须显式声明');
    // hosts 与 assets 至少要有一项：前者是联网入口，后者是随模块分发的离线媒体。
    // 两者皆空的模块既探不了活也播不了，应当在契约层就拦下。
    const hosts = Array.isArray(manifest.hosts) ? manifest.hosts : [];
    const assets = Array.isArray(manifest.assets) ? manifest.assets : [];
    assert.ok(
      hosts.length > 0 || assets.length > 0,
      'hosts 与 assets 不能同时为空：联网模块要声明域名，离线模块要声明内嵌媒体',
    );
    assert.match(
      manifest.mainSha256,
      /^[0-9a-f]{64}$/,
      'mainSha256 必须是 64 位小写十六进制',
    );
  });

  test(`${id}：必选导出齐全，可选导出按声明校验`, () => {
    const mod = loadModule(target);
    // categories / catalogPage / detail / resolveMedia 是契约必选；
    // search 只在 manifest 声明了 `search` 能力时才是必须的。
    for (const name of ['categories', 'catalogPage', 'detail', 'resolveMedia']) {
      assert.equal(typeof mod[name], 'function', `缺必选导出 ${name}`);
    }
    const manifest = readManifest(target);
    const declared = manifest.capabilities ?? [];
    if (declared.includes('search')) {
      assert.equal(
        typeof mod.search,
        'function',
        'manifest 声明了 search 能力但模块没实现',
      );
    } else if (typeof mod.search === 'function') {
      // 实现了但没声明：不算错，只是宿主不会调它，提示一句即可。
      assert.ok(true);
    }
  });

  test(`${id}：categories 返回非空数组且 id 唯一`, async () => {
    const mod = loadModule(target);
    const list = await mod.categories();
    assert.ok(Array.isArray(list), 'categories 必须返回数组');
    assert.ok(list.length > 0, 'categories 不能为空');
    const ids = list.map((c) => c.id);
    assert.equal(new Set(ids).size, ids.length, '分类 id 不能重复');
    assert.ok(
      ids.filter((x) => x === '').length <= 1,
      '空 id 分类最多一个（表示「全部」）',
    );
    for (const category of list) {
      assert.equal(typeof category.id, 'string', '分类 id 必须是字符串');
      assert.equal(typeof category.name, 'string', '分类 name 必须是字符串');
      assert.ok(category.name.length > 0, '分类 name 不能为空');
    }
  });

  test(`${id}：catalogPage 站点不可用时不崩在代码层面`, async () => {
    const mod = loadModule(target);
    try {
      const page = await mod.catalogPage(1, '');
      assert.ok(Array.isArray(page.items), 'items 必须是数组');
      assert.equal(typeof page.hasMore, 'boolean', 'hasMore 必须是布尔');
    } catch (error) {
      assert.ok(
        isSiteFailure(error),
        `404 时抛了代码级异常（应为站点级错误或空结果）：${error?.message}`,
      );
    }
  });

  test(`${id}：search 站点不可用时不崩在代码层面`, async (t) => {
    const mod = loadModule(target);
    if (typeof mod.search !== 'function') {
      t.skip('模块未实现 search（manifest 未声明该能力）');
      return;
    }
    try {
      const result = await mod.search(1, '测试');
      assert.ok(Array.isArray(result.items));
    } catch (error) {
      assert.ok(
        isSiteFailure(error),
        `404 时抛了代码级异常：${error?.message}`,
      );
    }
  });

  test(`${id}：detail 站点不可用时抛 Error 或返回完整结构`, async () => {
    const mod = loadModule(target);
    try {
      const detail = await mod.detail(`${id}:0`);
      assert.ok(Array.isArray(detail.chapters), 'chapters 必须是数组');
      assert.ok(detail.drama, 'drama 不能为空');
    } catch (error) {
      assert.ok(
        isSiteFailure(error),
        `detail 抛了代码级异常：${error?.message}`,
      );
    }
  });

  test(`${id}：resolveMedia 缺参时不产生未捕获异常`, async () => {
    const mod = loadModule(target);
    try {
      const media = await mod.resolveMedia({ drama: {}, chapter: {} });
      assert.ok(
        media === null || typeof media === 'object',
        'resolveMedia 必须返回对象或 null',
      );
    } catch (error) {
      assert.ok(
        isSiteFailure(error),
        `resolveMedia 抛了代码级异常：${error?.message}`,
      );
    }
  });

  test(`${id}：id 前缀铁律 —— host 生成的 id 带 <id>: 前缀`, () => {
    const host = makeHost(id);
    assert.equal(host.dramaId('42'), `${id}:42`, '必须是 <id>:<vid>');
    assert.equal(host.chapterId('42', '7'), `${id}:42:7`, '必须是 <id>:<sid>:<vid>');
  });

  // 内嵌媒体：声明必须合法、文件必须存在、resolveMedia 只能返回声明过的资产。
  // 这三条与宿主 module_assets.go 的三道闸一一对应。
  test(`${id}：assets 声明合法且文件存在`, () => {
    const manifest = readManifest(target);
    const assets = Array.isArray(manifest.assets) ? manifest.assets : [];
    for (const declared of assets) {
      assert.ok(
        !declared.startsWith('/') && !declared.includes('\\') && !declared.includes('..'),
        `资产路径不能是绝对路径、含反斜杠或跳出模块目录：${declared}`,
      );
      const extension = declared.slice(declared.lastIndexOf('.')).toLowerCase();
      assert.ok(
        ASSET_EXTENSIONS.has(extension),
        `不支持的资产类型 ${extension}：${declared}`,
      );
      const absolute = normalize(join(target.root, id, declared));
      assert.ok(
        absolute.startsWith(normalize(join(target.root, id)) + sep),
        `资产解析后必须仍在模块目录内：${declared}`,
      );
      assert.ok(existsSync(absolute), `声明的资产文件不存在：${declared}`);
      assert.ok(statSync(absolute).isFile(), `资产不是普通文件：${declared}`);
    }
  });

  test(`${id}：resolveMedia 返回的 asset 必须在 manifest.assets 白名单内`, async () => {
    const manifest = readManifest(target);
    const assets = Array.isArray(manifest.assets) ? manifest.assets : [];
    if (assets.length === 0) return; // 联网模块不走内嵌媒体
    const mod = loadModule(target);
    const detail = await mod.detail(`${id}:1`);
    const chapter = detail.chapters?.[0];
    assert.ok(chapter, 'detail 应至少返回一集');
    const media = await mod.resolveMedia({ drama: detail.drama, chapter });
    if (media === null || media.asset === undefined) return; // 走网络地址的模块不受此约束
    assert.ok(
      assets.includes(media.asset),
      `resolveMedia 返回的 asset「${media.asset}」未在 manifest.assets 中声明`,
    );
    assert.ok(
      existsSync(join(target.root, id, media.asset)),
      `resolveMedia 返回的资产文件不存在：${media.asset}`,
    );
  });
}
