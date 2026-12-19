import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/models.dart';
import 'diary_service.dart';

/// CENC（AES-CTR）加密 MP4 的本地预解密缓存。
///
/// 宿主把 `cencKey` 放进 `PlaybackPlan.decryptionKey`，但 Android 走
/// ExoWeftPlayer / LunaExoPlayer，这条路径根本不消费 decryptionKey
/// （只有 mpv 路径的 mpv_weft_player.dart 会拼 `decryption_key=`）。
/// 红果这类的 MP4 是 CENC-AES-CTR 加密体，直接交给 ExoPlayer 只会
/// `Source error`，所以播之前用 ffmpeg-kit 的 `-decryption_key`
/// （mov demuxer 的 CENC 解密）把一集解成明文落盘，再按本地文件播。
class CencMediaCache {
  CencMediaCache._();

  /// 最多保留的缓存集数（每集约 6.5MB）。
  static const int maxEntries = 4;

  static final Map<String, Future<String?>> _inflight = {};

  /// 是否需要预解密：有 key、不是本地文件、是 mp4（m3u8 走 HLS 的由宿主处理）。
  static bool needsDecrypt(PlaybackPlan plan) {
    if (plan.local || plan.decryptionKey.isEmpty) return false;
    final path = Uri.tryParse(plan.url)?.path ?? plan.url;
    return path.toLowerCase().endsWith('.mp4');
  }

  /// 返回可直接播的 plan；解密失败或不需要时原样返回。
  static Future<PlaybackPlan> prepare(
    PlaybackPlan plan, {
    required String cacheKey,
  }) async {
    if (!needsDecrypt(plan)) return plan;
    try {
      final decrypted = await _decrypt(plan, cacheKey);
      if (decrypted == null) return plan;
      return PlaybackPlan(
        url: decrypted,
        headers: const <String, String>{},
        decryptionKey: '',
        quality: plan.quality,
        qualities: plan.qualities,
        session: plan.session,
        danmakuId: plan.danmakuId,
        prefetchedBytes: plan.prefetchedBytes,
        expiresAt: plan.expiresAt,
        routeIndex: plan.routeIndex,
        routeCount: plan.routeCount,
      );
    } catch (error) {
      DiaryService.add('[Cenc] 预解密失败: $error');
      return plan;
    }
  }

  static Future<Directory> _cacheDir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/cenc_cache');
    await dir.create(recursive: true);
    return dir;
  }

  static String _fileName(String cacheKey) {
    final safe = cacheKey.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return safe.length > 96 ? safe.substring(0, 96) : safe;
  }

  static Future<String?> _decrypt(PlaybackPlan plan, String cacheKey) {
    final pending = _inflight[cacheKey];
    if (pending != null) return pending;
    final future = _run(plan, cacheKey);
    _inflight[cacheKey] = future;
    future.whenComplete(() => _inflight.remove(cacheKey));
    return future;
  }

  static Future<String?> _run(PlaybackPlan plan, String cacheKey) async {
    final dir = await _cacheDir();
    final target = File('${dir.path}/${_fileName(cacheKey)}.mp4');
    if (await target.exists() && await target.length() > 100 * 1024) {
      return target.path;
    }
    final temp = File('${target.path}.part.mp4');
    if (await temp.exists()) await temp.delete();

    DiaryService.add('[Cenc] 开始预解密: $cacheKey');
    final watch = Stopwatch()..start();

    Future<FFmpegSession> run(bool retagLevel) => FFmpegKit.executeWithArguments(<String>[
      '-hide_banner',
      '-loglevel',
      'error',
      '-nostdin',
      '-y',
      '-protocol_whitelist',
      'file,http,https,tcp,tls,crypto,data',
      '-decryption_key',
      plan.decryptionKey,
      '-i',
      plan.url,
      '-map',
      '0:v:0',
      '-map',
      '0:a:0?',
      '-c',
      'copy',
      // 红果 1080p 是 bytevc1（HEVC），但容器里 level_idc 被标成 186（6.2），
      // 手机硬解（SD855 上限 5.1）直接 `Format exceeds selected codec's capabilities`
      // 不出帧→位置不动→20s 后被判 stall。这里把 VPS/hvcC 的 level 改写到 5.1。
      if (retagLevel) ...<String>['-bsf:v', 'hevc_metadata=level=153'],
      '-f',
      'mp4',
      temp.path,
    ]);

    Future<bool> good() async => await temp.exists() && await temp.length() > 100 * 1024;

    var session = await run(true);
    var code = await session.getReturnCode();
    var ok = ReturnCode.isSuccess(code) && await good();
    if (!ok) {
      // 非 HEVC 流加 hevc_metadata 会报 not supported by bsf，退回原始参数再试一次。
      if (await temp.exists()) await temp.delete();
      session = await run(false);
      code = await session.getReturnCode();
      ok = ReturnCode.isSuccess(code) && await good();
    }
    if (!ok) {
      String detail = '';
      try {
        detail = (await session.getOutput()) ?? '';
        detail = detail.trim();
        if (detail.length > 500) detail = detail.substring(detail.length - 500);
      } catch (_) {}
      final stack = (await session.getFailStackTrace()) ?? '';
      if (await temp.exists()) {
        try {
          await temp.delete();
        } catch (_) {}
      }
      throw StateError('ffmpeg 返回 ${code?.getValue() ?? -1}: ${detail.isEmpty ? stack.trim() : detail}');
    }
    await temp.rename(target.path);
    DiaryService.add('[Cenc] 预解密完成: $cacheKey ${watch.elapsedMilliseconds}ms ${await target.length()}B');
    unawaited(_prune(dir, keep: target.path));
    return target.path;
  }

  /// 清理解密缓存（设置页入口）：删掉 cenc_cache 下所有解密出的 mp4。
  /// 返回删除文件数与释放字节数。
  static Future<({int files, int bytes})> clear() async {
    var files = 0;
    var bytes = 0;
    try {
      final dir = await _cacheDir();
      for (final f in dir.listSync().whereType<File>()) {
        final name = f.path.toLowerCase();
        if (!name.endsWith('.mp4')) continue;
        try {
          bytes += await f.length();
          await f.delete();
          files++;
        } catch (_) {}
      }
    } catch (_) {}
    return (files: files, bytes: bytes);
  }

  static Future<void> _prune(Directory dir, {required String keep}) async {
    try {
      final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.mp4') && f.path != keep).toList();
      if (files.length < maxEntries) return;
      files.sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
      for (final file in files.take(files.length - maxEntries + 1)) {
        try {
          file.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }
}
