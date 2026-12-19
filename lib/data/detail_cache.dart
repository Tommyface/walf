import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/models.dart';

/// 详情缓存条目：原生 `detail` 的原始响应体 + 写入时间。
///
/// 存**原始响应**而不是 [DramaDetail]，是因为 [Episode] 内部持有 `raw` 字段，
/// 播放时要把 `episode.raw` 原样回传给原生侧（`BridgePayload.resolve` 用它
/// 定位分集）。任何「结构化 → 再序列化」都会丢掉 Dart 侧不认识但原生侧
/// 需要的字段（各站源的 `vid` / `file` / `sign` / `spade_a` 等）。
class DetailCacheEntry {
  DetailCacheEntry(this.raw, {DateTime? storedAt})
    : storedAt = storedAt ?? DateTime.now();

  /// `{drama: {...}, chapters: [...], warning: ''}`
  final Map<String, dynamic> raw;

  /// 写入时间。内存与磁盘共用同一个时间戳，跨启动后 TTL 仍然准确。
  final DateTime storedAt;

  late final DramaDetail detail = DramaDetail.fromJson(raw);

  Duration get age => DateTime.now().difference(storedAt);

  Map<String, dynamic> toDiskJson() => {
    'storedAt': storedAt.millisecondsSinceEpoch,
    'raw': raw,
  };

  /// 从磁盘行恢复。格式异常或内容解析不出来一律返回 null，绝不抛错。
  static DetailCacheEntry? fromDiskJson(Object? value) {
    if (value is! Map) return null;
    final map = Map<String, dynamic>.from(value);
    final stored = map['storedAt'];
    final raw = map['raw'];
    if (stored is! int || raw is! Map) return null;
    try {
      final entry = DetailCacheEntry(
        Map<String, dynamic>.from(raw),
        storedAt: DateTime.fromMillisecondsSinceEpoch(stored),
      );
      // 触发一次解析：格式不对就地丢弃，避免脏条目带进 UI。
      entry.detail;
      return entry;
    } catch (_) {
      return null;
    }
  }
}

/// 详情缓存条目的新鲜度。
///
/// - [hot]：`age < memoryTtl`（默认 10 分钟），直接返回，不刷网络。
/// - [warm]：`memoryTtl <= age < diskTtl`（10 分钟 ~ 6 小时），
///   先返回旧数据秒开，同时后台静默刷新。
/// - [cold]：超过 `diskTtl`，磁盘里那份只在网络失败时当兼底用。
enum DetailFreshness { hot, warm, cold }

/// 详情两级缓存：内存 10 分钟 + 磁盘 6 小时。
///
/// 为什么需要：详情要抓整页 HTML 再解析（部分站源页面很大，含热搜榜等
/// 无关区块），是首页 → 详情 → 播放这条链上最慢的一环。缓存后重复进入
/// 同一部剧是 0 请求。
///
/// 三级兜底：
/// 1. 内存（10 分钟）：同一会话内反复进出秒开。
/// 2. 磁盘（6 小时）：冷启动 / 切源回来立刻有内容，同时后台刷新。
/// 3. 网络：真正去站源抓取，结果回写上面两层。
///
/// 与真果实现的差异（都是改进）：
/// - **整份索引一次载入内存**：真果每次未命中都重读整个 JSON 文件，
///   60 条 × 几十 KB 时每次进详情都要多读几 MB。这里进程内只读一次。
/// - **写盘串行化**：真果两个并发 `_storeDetail` 会各自「读盘 → 合并 →
///   覆盖写」，后写的把先写的条目冲掉。这里所有写入排在同一条 Future 链上。
/// - **失败重试上限**：目录建不出来时重试 3 次再永久关闭磁盘层，
///   不因为一次瞬时错误把跨启动加速永久废掉。
class DetailCache {
  DetailCache({
    this.memoryTtl = const Duration(minutes: 10),
    this.diskTtl = const Duration(hours: 6),
    this.maxEntries = 60,
  });

  /// 内存有效期。期内命中不发任何请求。
  final Duration memoryTtl;

  /// 磁盘有效期（跨启动）。
  final Duration diskTtl;

  /// 内存条目上限，超出按 `storedAt` 淘汰最旧。
  final int maxEntries;

  final _memory = <String, DetailCacheEntry>{};

  Directory? _dir;
  bool _diskLoaded = false;
  bool _diskBroken = false;
  int _diskFailures = 0;

  /// 写盘串行链：所有落盘排在同一行，避免并发读改写互相覆盖。
  Future<void> _chain = Future<void>.value();

  /// 缓存键：`source|剧 id`。
  ///
  /// 剧 id 本身已带 `source:` 前缀，这里再加一层 source 是为了清除时
  /// 能按前缀整站清掉，不用反解 id 格式。
  static String keyOf(Drama drama) => '${drama.source}|${drama.id}';

  /// 当前内存条目数（调试 / 自检用）。
  int get length => _memory.length;

  /// 只看内存，不碰磁盘。给同步路径用。
  DetailCacheEntry? peek(String key) => _memory[key];

  /// 读取：内存 → 磁盘索引。
  ///
  /// 磁盘索引整个进程只加载一次，之后所有未命中都是 O(1) 查表。
  /// 不在这里判 TTL：返回的条目可能很旧，由调用方按 [age] 分档。
  Future<DetailCacheEntry?> read(String key) async {
    final local = _memory[key];
    if (local != null) return local;
    await _ensureDiskLoaded();
    return _memory[key];
  }

  /// 条目的新鲜度分档。调用方按档位决定「直接返回 / 返回+后台刷新 / 走网络」。
  ///
  /// 为什么不区分「内存命中」还是「磁盘命中」：磁盘索引载入后条目就住在
  /// `_memory` 里，之后再判来源已经不可靠。只看 `storedAt` 到现在的距离
  /// 才能得到唯一且正确的答案——无论是本次进程存的，还是上次启动存的。
  DetailFreshness freshnessOf(DetailCacheEntry entry) {
    if (entry.age < memoryTtl) return DetailFreshness.hot;
    if (entry.age < diskTtl) return DetailFreshness.warm;
    return DetailFreshness.cold;
  }

  /// 写入：内存立即生效，落盘异步排队（失败不影响功能）。
  void store(String key, Map<String, dynamic> raw) {
    _memory[key] = DetailCacheEntry(raw);
    _evict();
    _chain = _chain.then((_) => _writeOnce());
  }

  /// 清掉某一站的全部缓存（内存 + 磁盘）。
  ///
  /// 键是 `source|id`，按前缀精确匹配，不做模糊包含，避免误伤别的站。
  Future<int> clearSource(String source) async {
    final prefix = '$source|';
    // 先载入磁盘索引：磁盘里那些还没进内存的条目会数成 0，界面会误报
    // 「没有可清的缓存」。
    await _ensureDiskLoaded();
    var removed = 0;
    for (final key in _memory.keys.toList()) {
      if (key.startsWith(prefix)) {
        _memory.remove(key);
        removed++;
      }
    }
    _chain = _chain.then((_) => _rewriteDisk(prefix));
    return removed;
  }

  /// 清空全部（同步多个站源后一次清干净 / 设置页手动清）。
  ///
  /// 返回被清掉的条数（内存 + 磁盘里仍在有效期内的）。
  ///
  /// 两个坑都在这一个方法里：
  /// 1. 不先 `_ensureDiskLoaded()` 就数 `_memory.length`，重启后内存是空的，
  ///    会数成 0 条——界面误报「没有可清的缓存」。
  /// 2. 以前这里用 `_writeOnce()` 落盘。那个方法是「读盘 → 合并内存 → 写回」，
  ///    内存清空后它把磁盘上的旧条目原样合并回去又写了一遍，磁盘一条没少。
  ///    必须走 `_rewriteDisk('')`：空前缀让 `startsWith('')` 恒真，全删。
  Future<int> clearAll() async {
    await _ensureDiskLoaded();
    final removed = _memory.length;
    _memory.clear();
    _chain = _chain.then((_) => _rewriteDisk(''));
    await _chain;
    return removed;
  }

  /// 等待所有排队中的落盘完成（退出前 / 测试用）。
  Future<void> flush() => _chain;

  /// 磁盘层是否已载入（诊断用）。
  bool get diskLoaded => _diskLoaded;

  // ---------------------------------------------------------------- 内部

  void _evict() {
    while (_memory.length > maxEntries) {
      String? oldestKey;
      DateTime? oldestAt;
      for (final entry in _memory.entries) {
        if (oldestAt == null || entry.value.storedAt.isBefore(oldestAt)) {
          oldestAt = entry.value.storedAt;
          oldestKey = entry.key;
        }
      }
      if (oldestKey == null) return;
      _memory.remove(oldestKey);
    }
  }

  /// 整份磁盘索引载入内存。进程内只做一次。
  Future<void> _ensureDiskLoaded() async {
    if (_diskLoaded) return;
    _diskLoaded = true;
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      final entries = decoded['entries'];
      if (entries is! Map) return;
      for (final row in entries.entries) {
        final key = row.key;
        if (key is! String) continue;
        final entry = DetailCacheEntry.fromDiskJson(row.value);
        if (entry == null) continue;
        if (entry.age > diskTtl) continue;
        _memory.putIfAbsent(key, () => entry);
      }
      _evict();
    } catch (_) {
      // 磁盘格式坏了就当没有缓存；下次写入会覆盖成干净格式。
    }
  }

  Future<void> _writeOnce() async {
    try {
      final file = await _file();
      if (file == null) return;
      final merged = <String, dynamic>{};
      // 内存已载入过磁盘索引时这里读盘是冗余的，但代价只有一次 readAsString，
      // 换来的是「store 早于任何 read」也能保住上一次运行留下的条目。
      if (await file.exists()) {
        try {
          final decoded = jsonDecode(await file.readAsString());
          if (decoded is Map && decoded['entries'] is Map) {
            merged.addAll(
              Map<String, dynamic>.from(decoded['entries'] as Map),
            );
          }
        } catch (_) {
          // 旧文件坏了直接丢弃，用内存内容重建。
        }
      }
      for (final entry in _memory.entries) {
        merged[entry.key] = entry.value.toDiskJson();
      }
      final cutoff = DateTime.now().subtract(diskTtl);
      merged.removeWhere((_, value) {
        if (value is! Map) return true;
        final stored = value['storedAt'];
        if (stored is! int) return true;
        return DateTime.fromMillisecondsSinceEpoch(stored).isBefore(cutoff);
      });
      await file.writeAsString(
        jsonEncode({'version': 1, 'entries': merged}),
      );
    } catch (_) {
      // 落盘失败只是失去跨启动加速，不影响功能。
    }
  }

  Future<void> _rewriteDisk(String prefix) async {
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map || decoded['entries'] is! Map) return;
      final entries = Map<String, dynamic>.from(decoded['entries'] as Map);
      entries.removeWhere((key, _) => key.startsWith(prefix));
      await file.writeAsString(
        jsonEncode({'version': 1, 'entries': entries}),
      );
    } catch (_) {
      // 磁盘清失败不影响内存已清：下次读会按 TTL 正常回源。
    }
  }

  Future<File?> _file() async {
    if (_diskBroken) return null;
    try {
      var dir = _dir;
      if (dir == null) {
        final support = await getApplicationSupportDirectory();
        dir = Directory('${support.path}${Platform.pathSeparator}detail_cache');
        if (!await dir.exists()) await dir.create(recursive: true);
        _dir = dir;
      }
      return File('${dir.path}${Platform.pathSeparator}details.json');
    } catch (_) {
      // 连续失败 3 次才永久关闭，避免一次瞬时 IO 错误废掉整层缓存。
      if (++_diskFailures >= 3) _diskBroken = true;
      return null;
    }
  }
}
