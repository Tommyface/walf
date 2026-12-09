import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const fixture = (name) => readFileSync(join(here, 'fixtures', name), 'utf8');

globalThis.host = {
  source: 'hongguo',
  dramaId: (id) => `hongguo:${id}`,
  chapterId: (sid, vid) => `hongguo:${sid}:${vid}`,
  base64Decode: (s) => Buffer.from(s, 'base64').toString('utf8'),
  fetch: ({ url }) => {
    if (url.includes('/category/')) {
      return { status: 200, body: fixture(url.includes('page=3') ? 'empty.html' : 'category.html') };
    }
    if (url.includes('/detail?series_id=')) return { status: 200, body: fixture('detail.html') };
    if (url.includes('/player/')) return { status: 200, body: fixture('player.html') };
    if (url.includes('/video/public/')) return { status: 404, body: '' };
    if (url.includes('/search/')) return { status: 200, body: '' };
    return { status: 404, body: '' };
  },
};

const mod = await import('../../../modules/hongguo/main.js');

test('catalogPage 第一页解析出 24 条，封面在白名单域', async () => {
  const page = await mod.catalogPage(1, 'real-drama');
  assert.equal(page.items.length, 24);
  assert.equal(page.hasMore, true);
  assert.ok(page.items.every((d) => d.cover.includes('byteimg.com')));
  assert.ok(page.items.every((d) => d.id.startsWith('hongguo:')));
  assert.ok(page.items.every((d) => d.title.length > 0));
});

test('第三页空结果返回 0 条，不塞旧数据', async () => {
  const page = await mod.catalogPage(3, 'real-drama');
  assert.equal(page.items.length, 0);
});

test('detail 的 vid 保留 v1_ 前缀，不转数字', async () => {
  const detail = await mod.detail('hongguo:12345');
  assert.equal(detail.chapters.length, 3);
  assert.equal(detail.chapters[0].currentEpisode, 1);
  assert.match(detail.chapters[0].videoUrl, /^v1_/);
  assert.match(detail.chapters[0].id, /^hongguo:12345:v1_/);
  assert.equal(detail.drama.totalEpisode, 3);
});

test('resolveMedia 优先取播放页 JSON-LD 的 contentUrl', async () => {
  const detail = await mod.detail('hongguo:12345');
  const media = await mod.resolveMedia({ drama: detail.drama, chapter: detail.chapters[0] });
  assert.equal(media.url, 'https://hongguoduanju.com/video/public/v1_abc001/360p.mp4');
  assert.equal(media.referer, 'https://hongguoduanju.com/');
});

test('search 在搜索页无 SSR 数据时回退分类页标题匹配', async () => {
  const result = await mod.search(1, '测试剧集5');
  assert.ok(result.items.length >= 1);
  assert.ok(result.items.some((d) => d.title === '测试剧集5'));
});
