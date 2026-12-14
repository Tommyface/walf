'use strict';
// 红果短剧（hongguoduanju.com）站源模块 · api 2
// 数据来自官网服务端渲染注入的 window._ROUTER_DATA，免登录、免签名。
// 目录：首页 homeSections + 四类榜单；搜索：本地过滤已抓取数据（官网搜索需签名，不依赖）；
// 详情：/detail?series_id=；播放：官网公开试看直链 /video/public/<vid>/360p.mp4。
// 所有网络请求只走 host.fetch；所有 id 一律经 host.dramaId / host.chapterId 生成。
// 尊重站点限制：只暴露官网公开试看集（accessible_episode_cnt），不绕过鉴权/付费。

var SITE = 'https://hongguoduanju.com';
var UA = 'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
  + '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

// 四个榜单分类：名字含「榜」会被宿主登记为榜单板，内容取 catalogPage 第一页。
// id 直接使用榜单 key，catalogPage 据此拼 /rank/<key>?page=N。
var RANKS = [
  { id: 'hot-drama', name: '热播榜' },
  { id: 'hot-real-drama', name: '真人剧榜' },
  { id: 'hot-comic-drama', name: '漫剧榜' },
  { id: 'hot-ai-drama', name: 'AI剧榜' }
];

var KNOWN_RANKS = ['hot-drama', 'hot-real-drama', 'hot-comic-drama', 'hot-ai-drama'];

function get(url) {
  var response = host.fetch({
    url: url,
    method: 'GET',
    headers: { 'User-Agent': UA, 'Referer': SITE + '/' },
    timeoutMs: 8000,
    cacheKey: 'hg:' + url,
    cacheTtlSec: 600
  });
  if (!response) throw new Error('请求失败：无响应');
  var status = Number(response.status || 0);
  if (status < 200 || status >= 400) throw new Error('请求失败：HTTP ' + status);
  return String(response.body || '');
}

// 从 HTML 里取出 _ROUTER_DATA 的 JSON 对象。失败返回 null，由调用方抛站点级错误。
function routerData(html) {
  if (!html) return null;
  var found = html.match(/_ROUTER_DATA\s*=\s*(\{[\s\S]*?\})\s*;/);
  if (!found) return null;
  try {
    return JSON.parse(found[1]);
  } catch (error) {
    return null;
  }
}

function loaderOf(html, key) {
  var data = routerData(html);
  if (!data || !data.loaderData) return null;
  return data.loaderData[key] || null;
}

function asText(value) {
  return String(value == null ? '' : value).trim();
}

function asTags(value) {
  if (!Array.isArray(value)) return [];
  var out = [];
  for (var i = 0; i < value.length && out.length < 8; i++) {
    var t = value[i];
    if (typeof t === 'string') {
      out.push(asText(t));
    } else if (t && typeof t === 'object') {
      var name = asText(t.name || t.show_name || t.tag_name);
      if (name) out.push(name);
    }
  }
  return out.filter(function (x) { return x.length > 0; });
}

// 兼容首页下划线字段与榜单驼峰字段两种命名。
function readField(item, snake, camel) {
  var v = item[snake];
  if (v == null || v === '') v = item[camel];
  return v;
}

function toDrama(item) {
  if (!item || typeof item !== 'object') return null;
  var sid = asText(readField(item, 'series_id', 'seriesId'));
  var title = asText(readField(item, 'series_title', 'title') || item.series_name);
  if (!sid || !title) return null;
  var tags = readField(item, 'tags', 'tags');
  return {
    id: host.dramaId(sid),
    sourceId: sid,
    title: title,
    cover: asText(readField(item, 'series_cover', 'cover')),
    description: asText(readField(item, 'series_intro', 'description')),
    totalEpisode: Number(readField(item, 'episode_cnt', 'episodeCount')) || 0,
    tags: asTags(tags)
  };
}

function dedupe(items) {
  var seen = {};
  var out = [];
  for (var i = 0; i < items.length; i++) {
    var sid = items[i].sourceId;
    if (!sid || seen[sid]) continue;
    seen[sid] = true;
    out.push(items[i]);
  }
  return out;
}

// 首页四个分区的视频汇总（免分页，作为「全部」）。
function homeItems() {
  var page = loaderOf(get(SITE + '/'), 'page');
  var sections = (page && page.homeSections) || [];
  var items = [];
  for (var s = 0; s < sections.length; s++) {
    var list = sections[s].video_list || [];
    for (var i = 0; i < list.length; i++) {
      var drama = toDrama(list[i]);
      if (drama) items.push(drama);
    }
  }
  return dedupe(items);
}

// 榜单列表：rankList 20 条/页，最多 5 页。
function rankItems(key, page) {
  var number = Math.max(1, Number(page) || 1);
  var url = SITE + '/rank/' + encodeURIComponent(key) + (number > 1 ? '?page=' + number : '');
  var board = loaderOf(get(url), 'rank_' + key + '/page');
  var content = (board && board.content) || {};
  var list = content.rankList || [];
  var items = [];
  for (var i = 0; i < list.length; i++) {
    var drama = toDrama(list[i]);
    if (drama) items.push(drama);
  }
  var pagination = content.pagination || {};
  var totalPages = Number(pagination.totalPages) || 1;
  return { items: dedupe(items), hasMore: number < totalPages };
}

function isRank(key) {
  return KNOWN_RANKS.indexOf(key) >= 0;
}

exports.categories = async function () {
  return RANKS.slice();
};

exports.catalogPage = async function (page, category) {
  var channel = asText(category);
  // 空分类（宿主自动补的「全部」）：汇总首页四个分区。
  if (!channel || channel === 'all') {
    return { items: homeItems(), hasMore: false };
  }
  // 已知榜单按 key 处理，未知分类回退到首页，保证脏数据不崩。
  if (isRank(channel)) return rankItems(channel, page);
  return { items: homeItems(), hasMore: false };
};

// 官网搜索接口需要签名，模块改为对已抓取的公开数据做本地标题匹配。
// 搜索页本身是客户端渲染无 SSR，因此抓取首页 + 四个榜单作为候选池。
exports.search = async function (page, query) {
  var keyword = asText(query);
  if (!keyword) return { items: [], hasMore: false };
  var number = Math.max(1, Number(page) || 1);
  if (number > 1) return { items: [], hasMore: false };

  var pool = [];
  var sources = [''].concat(KNOWN_RANKS);
  for (var s = 0; s < sources.length; s++) {
    try {
      var result = sources[s] === '' ? { items: homeItems() } : rankItems(sources[s], 1);
      pool = pool.concat(result.items || []);
    } catch (error) {
      // 单个来源失败不影响其它来源（宿主也会隔离）。
    }
  }
  var unique = dedupe(pool);
  var lower = keyword.toLowerCase();
  var items = unique.filter(function (drama) {
    return drama.title.toLowerCase().indexOf(lower) >= 0
      || (drama.tags || []).join(' ').toLowerCase().indexOf(lower) >= 0;
  });
  return { items: items.slice(0, 40), hasMore: false };
};

exports.detail = async function (sourceId) {
  // 入参可能是裸 sourceId，也可能是 <模块id>:<sourceId>（健康检测路径）。
  var raw = asText(sourceId);
  var sid = raw.indexOf(':') >= 0 ? raw.slice(raw.lastIndexOf(':') + 1) : raw;
  if (!sid) throw new Error('剧集标识无效');

  var board = loaderOf(get(SITE + '/detail?series_id=' + encodeURIComponent(sid)), 'detail_page');
  var detail = (board && board.seriesDetail) || null;
  if (!detail) throw new Error('详情数据解析失败：未返回剧集信息');

  var drama = toDrama(detail);
  if (!drama) throw new Error('详情数据解析失败：剧集字段缺失');
  drama.sourceId = sid;
  drama.id = host.dramaId(sid);

  // 官网网页只对前 accessible_episode_cnt 集给出可播 vid（试看），不绕过鉴权。
  var vids = Array.isArray(detail.vid_list) ? detail.vid_list : [];
  var chapters = [];
  for (var i = 0; i < vids.length; i++) {
    var vid = asText(vids[i]);
    if (!vid) continue;
    chapters.push({
      id: host.chapterId(sid, vid),
      sourceId: sid,
      videoId: vid,
      currentEpisode: chapters.length + 1,
      title: '第 ' + (chapters.length + 1) + ' 集',
      videoUrl: vid
    });
  }
  return { drama: drama, chapters: chapters };
};

exports.resolveMedia = async function (task) {
  var chapter = (task && task.chapter) || {};
  var raw = asText(chapter.videoUrl || chapter.videoId);
  if (!raw) throw new Error('分集缺少播放标识');
  // chapterId 形如 <模块id>:<sourceId>:<vid>，取最后一段为裸 vid。
  var vid = raw.indexOf(':') >= 0 ? raw.slice(raw.lastIndexOf(':') + 1) : raw;
  if (!vid) throw new Error('分集播放标识无效');
  // 官网公开试看直链，已验证支持 Range、可直接交给播放器；不额外发请求。
  var url = SITE + '/video/public/' + encodeURIComponent(vid) + '/360p.mp4';
  return { url: url, referer: SITE + '/', quality: '360p' };
};
