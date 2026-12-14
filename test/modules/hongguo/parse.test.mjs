import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';
import { moduleMainPath } from '../modules_root.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const fixture = (name) => readFileSync(join(here, 'fixtures', name), 'utf8');
const SITE = 'https://hongguoduanju.com';

// 真实站点响应（2026-12-13 抓取），按 URL 分发：
// 首页 / → home.html，榜单 /rank/* → rank.html，详情 → detail.html。
globalThis.host = {
  source: 'hongguo',
  dramaId: (id) => `hongguo:${id}`,
  chapterId: (sid, vid) => `hongguo:${sid}:${vid}`,
  fetch: ({ url }) => {
    if (url === SITE + '/' || url === SITE) return { status: 200, body: fixture('home.html') };
    if (url.includes('/rank/')) return { status: 200, body: fixture('rank.html') };
    if (url.includes('/detail?series_id=')) return { status: 200, body: fixture('detail.html') };
    return { status: 404, body: '' };
  },
};

const mod = await import(pathToFileURL(moduleMainPath('hongguo')).href);

test('categories 返回四个榜单分类', async () => {
  const list = await mod.categories();
  assert.equal(list.length, 4);
  assert.ok(list.every((c) => c.name.includes('榜')));
  assert.equal(new Set(list.map((c) => c.id)).size, 4);
});

test('catalogPage 空分类从首页解析出条目，id 带前缀、封面合法', async () => {
  const page = await mod.catalogPage(1, '');
  assert.ok(page.items.length >= 10, `首页应解析出多条，实得 ${page.items.length}`);
  assert.equal(page.hasMore, false);
  assert.ok(page.items.every((d) => d.id.startsWith('hongguo:')));
  assert.ok(page.items.every((d) => d.title.length > 0));
  assert.ok(page.items.every((d) => !d.cover || /^https?:\/\//.test(d.cover)));
});

test('catalogPage 榜单解析出条目', async () => {
  const page = await mod.catalogPage(1, 'hot-drama');
  assert.ok(page.items.length >= 10, `榜单应解析出多条，实得 ${page.items.length}`);
  assert.ok(page.items.every((d) => d.id.startsWith('hongguo:')));
});

test('detail 的 vid 保留 v1_ 前缀，不转数字，章节序号连续', async () => {
  const detail = await mod.detail('hongguo:7716780478744759358');
  assert.ok(detail.chapters.length >= 1);
  assert.equal(detail.chapters[0].currentEpisode, 1);
  assert.match(detail.chapters[0].videoUrl, /^v1_/);
  assert.match(detail.chapters[0].id, /^hongguo:7716780478744759358:v1_/);
  assert.equal(detail.drama.totalEpisode, 400);
});

test('resolveMedia 直接从 vid 拼公开试看直链，不依赖播放页', async () => {
  const detail = await mod.detail('hongguo:7716780478744759358');
  const media = await mod.resolveMedia({ drama: detail.drama, chapter: detail.chapters[0] });
  const vid = detail.chapters[0].videoUrl;
  assert.equal(media.url, `${SITE}/video/public/${vid}/360p.mp4`);
  assert.equal(media.referer, SITE + '/');
});

test('search 本地过滤能命中真实剧名', async () => {
  const catalog = await mod.catalogPage(1, '');
  const keyword = catalog.items[0].title;
  const result = await mod.search(1, keyword);
  assert.ok(result.items.length >= 1);
  assert.ok(result.items.some((d) => d.title === keyword));
});
