import 'dart:convert';

/// 内容类型：与 Go 侧 contentKind 一一对应。
abstract final class ContentKind {
  static const all = '';
  static const shortDrama = 'short_drama';
  static const liveAction = 'live_action';
  static const video = 'video';
  static const aiDuanju = 'ai_duanju';
  static const aiManhua = 'ai_manhua';
  static const aiMogai = 'ai_mogai';
  static const aiHuanlian = 'ai_huanlian';

  static const labels = <String, String>{
    all: '全部',
    shortDrama: '短剧',
    liveAction: '真人剧',
    video: '视频',
    aiDuanju: 'AI 短剧',
    aiManhua: 'AI 漫剧',
    aiMogai: 'AI 魔改',
    aiHuanlian: 'AI 换脸',
  };
}
