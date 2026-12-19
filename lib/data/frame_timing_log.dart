import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dart:ui' show FramePhase, PlatformDispatcher;

import 'package:flutter/scheduler.dart';
import 'package:path_provider/path_provider.dart';

/// 慢帧日志：release 下用 `addTimingsCallback` 把掉帧现场落到
/// `files/logs/frames.log`（一行一条 JSON，只写慢帧 + 周期汇总）。
///
/// 用途：排查残余 117–250ms 偶发帧时，`dumpsys SurfaceFlinger --latency`
/// 只能看到「掉了」，看不出是 build 慢还是 raster 慢；这里两个耗时都记。
///
/// 阈值：totalSpan ≥ [slowFrameThresholdMs]（≈2 帧 60Hz）算慢帧。
/// 文件超过 [maxBytes] 时只保留后半段（滚动）。
class FrameTimingLog {
  FrameTimingLog._();

  static const int slowFrameThresholdMs = 24;
  static const int maxBytes = 512 * 1024;
  static const int flushDelayMs = 1500;

  static final List<String> _pending = <String>[];
  static final List<Map<String, int>?> _frameMarks = <Map<String, int>?>[];
  static final Stopwatch _clock = Stopwatch()..start();
  static int _uiStartUs = -1;
  static Timer? _timer;
  static bool _installed = false;
  static int _windowFrames = 0;
  static int _windowSlow = 0;
  static double _windowMaxMs = 0;
  static int _windowRasterSlow = 0;
  static int _frameBeginUs = 0;
  static int _drawStartUs = 0;
  static int _rssBeginKb = 0;
  static int _frameCounter = 0;

  static void install() {
    if (_installed) return;
    _installed = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _hookDispatcher();
    // 帧级 UI 线程耗时：persistentFrameCallback 在 build 之前跑，
    // postFrameCallback 在 layout/paint 之后跑，两者之差 = build+layout+paint。
    // `FrameTiming.buildDuration` 就是这个值，但它分不出「widget build」与
    // 「layout/paint」；把总时长也记进 PerfMark，就能用 homeb/appb/navb 之和
    // 反推 layout/paint 占了多大一块。
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      // 本回调在 WidgetsBinding.drawFrame 之后跑（同一次 handleDrawFrame 内），
      // 此刻已过 build+layout+paint → 用 onDrawFrame 的起点算出 draw 段总耗时。
      if (_drawStartUs > 0) {
        PerfMark.add('draw', _clock.elapsedMicroseconds - _drawStartUs);
      }
      if (_frameBeginUs > 0 && _drawStartUs > 0) {
        PerfMark.add('prep', _drawStartUs - _frameBeginUs);
      }
      _uiStartUs = _clock.elapsedMicroseconds;
      // 把上一帧累计的 PerfMark 存成快照，供慢帧记录配对。
      _frameMarks.add(PerfMark.takeFrame());
      if (_frameMarks.length > 64) _frameMarks.removeAt(0);
      SchedulerBinding.instance.addPostFrameCallback(_afterFrame);
    });
  }

  /// 包一层 PlatformDispatcher 的帧回调，拿到 onBeginFrame / onDrawFrame 的墙钟。
  /// FrameTiming 只给 buildStart→buildFinish 总段；分不出屏外到底在
  /// 「引擎/事件循环」还是「drawFrame 内部」，这两个墙钟是唯一的切口。
  static void _hookDispatcher() {
    try {
      // 必须先让 SchedulerBinding 注册自己的帧回调（它用的是 `??=`，
      // 不先注册就被我们占位 → 框架永远收不到 onBeginFrame → 首帧后死机）。
      SchedulerBinding.instance.ensureFrameCallbacksRegistered();
      final dispatcher = PlatformDispatcher.instance;
      final prevBegin = dispatcher.onBeginFrame;
      final prevDraw = dispatcher.onDrawFrame;
      if (prevBegin == null || prevDraw == null) return;
      dispatcher.onBeginFrame = (Duration t) {
        final t0 = _clock.elapsedMicroseconds;
        _frameBeginUs = t0;
        if ((_frameCounter++ & 7) == 0) _rssBeginKb = _rssKb();
        prevBegin(t);
        // begin 段：onBeginFrame 入口→返回（含 transient callbacks / tickers）。
        // 与 draw 分开口，引擎窗口里的 95ms 就能落到「begin」还是「两者之外」。
        PerfMark.add('begin', _clock.elapsedMicroseconds - t0);
      };
      dispatcher.onDrawFrame = () {
        _drawStartUs = _clock.elapsedMicroseconds;
        prevDraw();
      };
    } catch (_) {
      // 拿不到就只损失两个分段。
    }
  }

  /// 常驻内存（KB）：`/proc/self/statm` 第二列（resident pages）× 4KB。
  /// 只给慢帧记录用，看大 build 帧前后 RSS 是否骤降（Dart GC 假设）。
  static int _rssKb() {
    try {
      final parts = File('/proc/self/statm').readAsStringSync().split(' ');
      if (parts.length < 2) return 0;
      return int.parse(parts[1]) * 4;
    } catch (_) {
      return 0;
    }
  }

  static void _afterFrame(Duration _) {
    final start = _uiStartUs;
    if (start < 0) return;
    _uiStartUs = -1;
    PerfMark.add('uiwork', _clock.elapsedMicroseconds - start);
  }

  /// 上一帧的 rasterFinish（引擎单调 µs，和 FrameTiming 同一钟）。
  static int _prevRasterFinishUs = 0;

  static int _phase(FrameTiming t, FramePhase p) {
    try {
      return t.timestampInMicroseconds(p);
    } catch (_) {
      return 0;
    }
  }

  static void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      _windowFrames += 1;
      final totalMs = timing.totalSpan.inMicroseconds / 1000.0;
      final buildMs = timing.buildDuration.inMicroseconds / 1000.0;
      final rasterMs = timing.rasterDuration.inMicroseconds / 1000.0;
      // 每帧都取走一份，不论快慢，否则 _frameMarks 会跟帧序号错位。
      final marks = _frameMarks.isEmpty ? null : _frameMarks.removeAt(0);
      // 阶段时间戳（相对 vsyncStart，µs → ms）：
      //   [0]=vsync→buildStart [1]=buildStart→buildFinish
      //   [2]=buildFinish→rasterStart [3]=rasterStart→rasterFinish
      // 检验「大 build 帧是不是在等前一帧 raster」/ pipeline 重叠。
      final vs = _phase(timing, FramePhase.vsyncStart);
      final bs = _phase(timing, FramePhase.buildStart);
      final bf = _phase(timing, FramePhase.buildFinish);
      final rs = _phase(timing, FramePhase.rasterStart);
      final rf = _phase(timing, FramePhase.rasterFinish);
      final prevRf = _prevRasterFinishUs;
      if (rf > 0) _prevRasterFinishUs = rf;
      if (totalMs > _windowMaxMs) _windowMaxMs = totalMs;
      if (totalMs < slowFrameThresholdMs) continue;
      _windowSlow += 1;
      if (rasterMs >= 16.0) _windowRasterSlow += 1;
      _pending.add(jsonEncode(<String, dynamic>{
        'time': DateTime.now().toIso8601String(),
        'totalMs': _round(totalMs),
        'buildMs': _round(buildMs),
        'rasterMs': _round(rasterMs),
        'vsyncMs': _round(timing.vsyncOverhead.inMicroseconds / 1000.0),
        // 四段相对 vsync 的起点（ms）；prev 是上一帧 rasterFinish 距本帧 vsync 的间隔。
        if (vs > 0 && bf > vs)
          'ph': <double>[
            _round((bs - vs) / 1000.0),
            _round((bf - bs) / 1000.0),
            _round((rs - bf) / 1000.0),
            _round((rf - rs) / 1000.0),
          ],
        if (prevRf > 0 && vs > 0) 'prev': _round((vs - prevRf) / 1000.0),
        // 常驻内存（KB）：验证 Dart GC 大暂停假设。
        'rss': _rssKb(),
        if (_rssBeginKb > 0) 'rssB': _rssBeginKb,
        // 这一帧真正跑过的 PerfMark（tag -> 毫秒，只留 ≥1ms 的，避免长廊）。
        if (marks != null && marks.isNotEmpty)
          'fm': <String, int>{
            for (final e in marks.entries)
              if (e.value >= 1000) e.key: (e.value / 1000).round(),
          },
      }));
    }
    if (_pending.isNotEmpty || _windowFrames >= 60) {
      _timer ??= Timer(const Duration(milliseconds: flushDelayMs), _flush);
    }
  }

  static double _round(double value) =>
      double.parse(value.toStringAsFixed(1));

  static Future<void> _flush() async {
    _timer = null;
    final marks = PerfMark.drain();
    if (_pending.isEmpty && _windowFrames == 0 && marks == null) return;
    final lines = <String>[];
    if (_windowFrames > 0 || marks != null) {
      lines.add(jsonEncode(<String, dynamic>{
        'time': DateTime.now().toIso8601String(),
        'summary': true,
        'frames': _windowFrames,
        'slow': _windowSlow,
        'rasterSlow': _windowRasterSlow,
        'maxTotalMs': _round(_windowMaxMs),
        if (marks != null) 'marks': marks,
        if (PerfMark.bytesIn > 0 || PerfMark.bytesOut > 0)
          'bytes': <int>[PerfMark.bytesIn, PerfMark.bytesOut],
      }));
      PerfMark.resetBytes();
    }
    lines.addAll(_pending);
    _pending.clear();
    _windowFrames = 0;
    _windowSlow = 0;
    _windowRasterSlow = 0;
    _windowMaxMs = 0;
    try {
      final support = await getApplicationSupportDirectory();
      final file = File('${support.path}/logs/frames.log');
      await file.parent.create(recursive: true);
      if (await file.exists() && await file.length() > maxBytes) {
        final bytes = await file.readAsBytes();
        await file.writeAsBytes(
          bytes.sublist(bytes.length ~/ 2),
          mode: FileMode.write,
          flush: true,
        );
      }
      await file.writeAsString(
        '${lines.join('\n')}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // 日志失败不影响业务。
    }
  }
}

/// 主 isolate 分段计时：把「帧开始前就忙」（vsync 等待）拆到具体代码段。
///
/// 用累计表 `tag -> [次数, 总毫秒, 最大毫秒]`，随 frames.log 的 summary 一起落盘。
/// 诊断包开启（[enabled]），正常发布把它置 false 即零开销。
class PerfMark {
  PerfMark._();

  /// 埋点开关：默认关闭（生产形态）。`files/perfdiag` 存在时打开，
  /// 所有 `PerfMark.wrap` 才真正计时并写进慢帧记录。
  /// 249 实测：关掉后慢帧中位数不变，说明埋点本身不是负担。
  static bool enabled = false;

  static const String probeDir = '/data/data/com.weft.player/files';

  static void probe() {
    try {
      enabled = File('$probeDir/perfdiag').existsSync();
    } catch (_) {
      enabled = false;
    }
  }
  static final Stopwatch _clock = Stopwatch()..start();
  static final Map<String, List<int>> _stats = <String, List<int>>{};
  static Map<String, int> _frameStats = <String, int>{};
  static int bytesIn = 0;
  static int bytesOut = 0;

  static T wrap<T>(String tag, T Function() body) {
    if (!enabled) return body();
    final t0 = _clock.elapsedMicroseconds;
    try {
      return body();
    } finally {
      add(tag, _clock.elapsedMicroseconds - t0);
    }
  }

  /// 直接记一段耗时（微秒），给不方便包闭包的地方用。
  static void add(String tag, int micros) {
    if (!enabled) return;
    final s = _stats.putIfAbsent(tag, () => <int>[0, 0, 0]);
    s[0] += 1;
    s[1] += micros;
    if (micros > s[2]) s[2] = micros;
    // 帧级归属：同一帧里同 tag 可能嵌套多层（homeb 包 catalogb），
    // 这里只累加，阅读时看最大值即可看出哪一段最贵。
    _frameStats[tag] = (_frameStats[tag] ?? 0) + micros;
  }

  /// 取走当前帧累计的 `tag -> 微秒` 并清空（由 FrameTimingLog 每帧调一次）。
  static Map<String, int> takeFrame() {
    if (_frameStats.isEmpty) return const <String, int>{};
    final out = _frameStats;
    _frameStats = <String, int>{};
    return out;
  }

  static void addBytes(int input, int output) {
    if (!enabled) return;
    bytesIn += input;
    bytesOut += output;
  }

  static void resetBytes() {
    bytesIn = 0;
    bytesOut = 0;
  }

  /// 取出累计表并清空：`{tag: [count, totalMs, maxMs]}`；空则 null。
  static Map<String, dynamic>? drain() {
    if (_stats.isEmpty) return null;
    final out = <String, dynamic>{};
    for (final e in _stats.entries) {
      out[e.key] = <int>[
        e.value[0],
        (e.value[1] / 1000).round(),
        (e.value[2] / 1000).round(),
      ];
    }
    _stats.clear();
    return out;
  }
}
