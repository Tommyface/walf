import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../data/core_bridge.dart';
import '../../data/diary_service.dart';
import '../../data/frame_timing_log.dart';
import '../../ui/components/app_layout.dart';
import '../../ui/theme/design_tokens.dart';
import '../../domain/models.dart';
import '../../ui/components/remote_widgets.dart';
import '../../ui/components/cover_gate.dart';
import '../../repository/app_repository.dart';

part 'commonwidgets_3.dart';
part 'commonwidgets_2.dart';

Future<void> saveUserChange(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error, stackTrace) {
    // 用户已看到 snackbar；异常详情只进日记，便于线上定位是存储还是权限问题。
    DiaryService.add('[Save] 用户设置保存失败: $error\n$stackTrace');
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未能保存，请检查存储空间和权限后重试。')));
    }
  }
}

class RefreshAction extends StatefulWidget {
  const RefreshAction({
    super.key,
    required this.loading,
    required this.tooltip,
    required this.onPressed,
  });
  final bool loading;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  State<RefreshAction> createState() => _RefreshActionState();
}

class _RefreshActionState extends State<RefreshAction>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotation;

  @override
  void initState() {
    super.initState();
    _rotation = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
    if (widget.loading) _rotation.repeat();
  }

  @override
  void didUpdateWidget(covariant RefreshAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loading == oldWidget.loading) return;
    if (widget.loading) {
      _rotation.repeat();
    } else {
      _rotation.reset();
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    value: widget.loading ? '正在更新' : null,
    child: IconButton(
      tooltip: widget.loading ? '正在更新' : widget.tooltip,
      onPressed: widget.loading ? null : widget.onPressed,
      disabledColor: widget.loading
          ? Theme.of(context).colorScheme.primary
          : null,
      icon: RotationTransition(
        turns: _rotation,
        child: const Icon(Icons.refresh_rounded),
      ),
    ),
  );
}

class DramaCover extends StatelessWidget {
  const DramaCover({
    super.key,
    required this.drama,
    required this.repository,
    this.radius = 14,
    this.cacheWidth,
    this.background,
  });
  final Drama drama;
  final AppRepository repository;
  final double radius;
  /// 海报底色渐变。传入时用它替代默认的占位色，调用方就不必在卡片里
  /// 再叠一层径向渐变 DecoratedBox。
  final List<Color>? background;
  /// 海报解码宽度。传 null 时用原实现的 440。
  final int? cacheWidth;
  static const imagesDisabled = bool.fromEnvironment('DISABLE_REMOTE_IMAGES');

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = Container(
      decoration: BoxDecoration(
        gradient: background != null
            ? RadialGradient(
                center: const Alignment(-0.44, -0.56),
                radius: 1.1,
                colors: background!,
              )
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [colors.surfaceContainerHighest, colors.surfaceContainer],
              ),
      ),
      child: Center(
        child: Icon(
          Icons.movie_creation_outlined,
          size: 40,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
    final body = Stack(
      fit: StackFit.expand,
      children: [
          placeholder,
          if (!imagesDisabled && drama.id.isNotEmpty)
            CachedCoverImage(
              key: ValueKey('${drama.id}\u0000${drama.cover}'),
              drama: drama,
              repository: repository,
              placeholder: placeholder,
              cacheWidth: cacheWidth,
            ),
          // 底部渐变遮罩与琥珀描边合并为一个 DecoratedBox：
          // 原来两层叠在每张卡上，每层都要单独分配 Skia 绘制层。
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius:
                      radius > 0 ? BorderRadius.circular(radius) : null,
                  gradient: LinearGradient(
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: .78),
                    ],
                  ),
                  border: Border.all(
                    color: DramaX.cta.withValues(alpha: .5),
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
          if (drama.episodes > 0)
            Positioned(
              left: 9,
              bottom: 9,
              child: Text(
                '共 ${drama.episodes} 集',
                style: const TextStyle(
                  color: DramaX.cta,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          if (drama.vip)
            Positioned(
              left: 8,
              top: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF6C86B),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'VIP',
                  style: TextStyle(
                    color: Color(0xFF40300D),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
      ],
    );
    // radius==0 时不再套 ClipRRect：外层 Material 已做圆角裁剪，
    // 少一个 Skia saveLayer，滚动时每帧少 N 个离屏图层。
    if (radius <= 0) return body;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: body,
    );
  }
}

class CachedCoverImage extends StatefulWidget {
  const CachedCoverImage({
    super.key,
    required this.drama,
    required this.repository,
    required this.placeholder,
    this.cacheWidth,
  });
  final Drama drama;
  final AppRepository repository;
  final Widget placeholder;
  final int? cacheWidth;
  @override
  State<CachedCoverImage> createState() => _CachedCoverImageState();
}
