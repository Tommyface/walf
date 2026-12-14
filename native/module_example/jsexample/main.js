// 离线示例模块：假数据目录 + 随模块分发的本地测试视频。
//
// 与真实站源模块的区别：这里不调用 host.fetch，也不访问任何外部服务。
// 播放地址走 manifest.assets 里声明的内嵌媒体，由宿主直接读模块目录，
// 因此全新设备装上就能验证「装模块 → 出现内容 → 能播放」的完整链路。
//
// 内嵌媒体怎么来的：
//   ffmpeg -f lavfi -i testsrc2=size=320x180:rate=12 -f lavfi -i sine=frequency=440 \
//          -t 6 -c:v libx264 -g 24 -pix_fmt yuv420p -c:a aac clear.mp4
//   ffmpeg -i clear.mp4 -c copy -hls_time 2 -hls_list_size 0 \
//          -hls_segment_filename media/seg-%d.ts media/index.m3u8
// 重新生成后必须同步更新 manifest.assets，并跑 fill_module_digest.py 回填摘要。

const categories = [
  { id: "romance", name: "言情" },
  { id: "suspense", name: "悬疑" },
];
const dramasPerPage = 12;
const pages = 3;
const episodes = 8;
// 随模块分发的播放列表；必须在 manifest.assets 白名单里。
const playlistAsset = "media/index.m3u8";

function validCategory(category) {
  return category === "" || categories.some((entry) => entry.id === category);
}

function drama(sourceId) {
  const title = "JS 示例短剧 " + sourceId;
  return {
    id: host.dramaId(sourceId),
    source: host.source,
    sourceId,
    title,
    name: title,
    desc: "JS 示例模块生成的假数据，播放地址为随模块分发的本地测试视频。",
    intro: "JS 示例模块生成的假数据，播放地址为随模块分发的本地测试视频。",
    totalEpisode: episodes,
  };
}

function dramaPage(page, sourceId) {
  if (page < 1 || page > pages) {
    return { items: [], hasMore: false };
  }
  const items = [];
  for (let offset = 1; offset <= dramasPerPage; offset++) {
    items.push(drama(sourceId((page - 1) * dramasPerPage + offset)));
  }
  return { items, hasMore: page < pages };
}

module.exports = {
  validCategory,

  async categories() {
    return categories;
  },

  async catalogPage(page, category) {
    if (!validCategory(category)) {
      throw new Error("JS 示例模块没有分类 " + category);
    }
    const prefix = category || categories[0].id;
    return dramaPage(page, (index) => prefix + "-" + index);
  },

  async search(page, query) {
    if (query.trim() === "") {
      return { items: [], hasMore: false };
    }
    return dramaPage(page, (index) => "search-" + index);
  },

  async detail(sourceId) {
    if (sourceId.trim() === "") {
      throw new Error("JS 示例模块剧集 ID 为空");
    }
    const chapters = [];
    for (let episode = 1; episode <= episodes; episode++) {
      chapters.push({
        id: host.chapterId(sourceId, String(episode)),
        source: host.source,
        title: "第 " + episode + " 集",
        currentEpisode: episode,
      });
    }
    return { drama: drama(sourceId), chapters };
  },

  // 返回内嵌媒体而不是网络地址：宿主校验 manifest.assets 后直接读模块目录。
  // 每一集都指向同一份测试视频——示例模块验的是链路通不通，不是内容。
  async resolveMedia(task) {
    const chapter = task && task.chapter ? task.chapter : {};
    if (!chapter.id) {
      throw new Error("JS 示例模块缺少章节信息");
    }
    return {
      asset: playlistAsset,
      durationMs: 6000,
    };
  },
};
