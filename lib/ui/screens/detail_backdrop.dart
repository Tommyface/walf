part of 'detail_screen.dart';

/// 详情页头图：海报铺满 + 上下双向渐隐，正文从下方浮上来盖住底部。
///
/// 高度 268 与正文上浮 74 是一组：268 是「一张 2:3 海报露出上半部分」的高度，
/// 74 是正文卡片的圆角半径（20）+ 两行标题的视觉高度。两者相减剩 194，
/// 刚好让海报的主体（人物面部）留在可见区。
///
/// 渐隐不用 `ImageFilter.blur`：头图背后就是页面底色，模糊采样拿不到新信息，
/// 只会每帧多一次离屏渲染。用纯线性渐变到 `surface` 更便宜，效果一样。
class DetailBackdrop extends StatelessWidget {
  const DetailBackdrop({
    super.key,
    required this.drama,
    required this.repository,
    this.height = WeftDimens.heroHeight,
  });

  final Drama drama;
  final AppRepository repository;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.colorScheme.surface;
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 海报按 cover 铺满：`DramaCover` 只按宽高比自适应，头图需要裁切。
          FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: height * WeftDimens.posterRatio,
              height: height,
              child: DramaCover(
                drama: drama,
                repository: repository,
                radius: 0,
                cacheWidth: 720,
              ),
            ),
          ),
          // 顶部压暗：让状态栏图标与返回按钮在浅色海报上也看得清。
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  surface.withValues(alpha: 0.72),
                  surface.withValues(alpha: 0),
                ],
                stops: const [0, 0.42],
              ),
            ),
          ),
          // 底部渐隐：接住上浮的正文卡片，避免出现硬边。
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [
                  surface,
                  surface.withValues(alpha: 0.86),
                  surface.withValues(alpha: 0),
                ],
                stops: const [0, 0.28, 0.62],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
