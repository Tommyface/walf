import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme/weft_tokens.dart';

/// 澜影启动动画（方案 C「轨道横移」）。
///
/// 时间轴与 `splash_c.html` 逐帧对齐，总长 1360ms：
/// - 0-480ms    字标自右 96px 滑入（镜头入轨）
/// - 0-1120ms   远层网格左移 190px（视差慢层）
/// - 40-800ms   中层青绿光轨左移 240px
/// - 160-780ms  光晕由 0 起 620ms 放大淡入
/// - 430-810ms  字面扫光
/// - 600-1020ms 镜头拉远 scale 1.0 → 0.94
/// - 660-840ms  下方 64px 细线展开
/// - 1000-1200ms 字标上移 10px 淡出
/// - 1020-1300ms 整层淡出，露出首页
///
/// [reveal] 为 false 时动画停在 1000ms 定帧（字标常驻等首页），
/// 变为 true 后接着走完 1000→1360ms 的退场并回调 [onFinished]。
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.reveal, this.onFinished});

  /// 首页是否已就绪。
  final bool reveal;

  /// 整层淡出结束（动画走完）时回调。
  final VoidCallback? onFinished;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const int _totalMs = 1360;
  static const int _holdMs = 1000;
  static const double _holdValue = _holdMs / _totalMs;

  static const Curve _panCurve = Cubic(0.16, 0.74, 0.2, 1);
  static const Curve _pullCurve = Cubic(0.3, 0.55, 0.3, 1);
  static const Curve _railFarCurve = Cubic(0.2, 0.62, 0.2, 1);
  static const Curve _railMidCurve = Cubic(0.16, 0.66, 0.2, 1);
  static const Curve _glintCurve = Cubic(0.3, 0, 0.4, 1);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: _totalMs),
  );

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener(_onStatus);
    _controller.animateTo(
      _holdValue,
      duration: const Duration(milliseconds: _holdMs),
    );
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (_controller.value >= 0.999) {
      widget.onFinished?.call();
      return;
    }
    _continueIfRevealed();
  }

  void _continueIfRevealed() {
    if (!widget.reveal || !mounted) return;
    if (_controller.value >= 0.999) return;
    final remain = (_totalMs * (1 - _controller.value)).round();
    _controller.animateTo(
      1.0,
      duration: Duration(milliseconds: remain < 1 ? 1 : remain),
    );
  }

  @override
  void didUpdateWidget(covariant SplashScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reveal && !oldWidget.reveal) _continueIfRevealed();
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  static double _span(int from, int to, double ms, Curve curve) {
    final t = ((ms - from) / (to - from)).clamp(0.0, 1.0);
    return curve.transform(t);
  }

  @override
  Widget build(BuildContext context) {
    return AbsorbPointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final ms = _controller.value * _totalMs;

          // 整层淡出 1020-1300
          final veilOpacity = 1 - _span(1020, 1300, ms, Curves.easeOut);

          // 字标淡出 1000-1200（上移 10px）
          final outT = _span(1000, 1200, ms, Curves.easeIn);
          final stackOpacity = 1 - outT;
          final stackY = -10.0 * outT;

          // 镜头横移 80-560（字标自右 96px 滑入）
          final panT = _span(80, 560, ms, _panCurve);
          final panX = 96.0 * (1 - panT);
          final panOpacity = (panT / 0.18).clamp(0.0, 1.0);

          // 镜头拉远 600-1020（1.0 → 0.94）
          final pullScale = 1 - 0.06 * _span(600, 1020, ms, _pullCurve);

          // 远层网格 0-1120，左移 190px
          final farT = _span(0, 1120, ms, _railFarCurve);
          final farX = -190.0 * (1 - farT);
          final farOpacity = (farT / 0.22).clamp(0.0, 1.0);

          // 中层光轨 40-800，左移 240px
          final midT = _span(40, 800, ms, _railMidCurve);
          final midX = -240.0 * (1 - midT);
          var midOpacity = (midT / 0.20).clamp(0.0, 1.0);
          if (midT > 0.8) {
            midOpacity *= (1 - (midT - 0.8) / 0.2).clamp(0.0, 1.0);
          }

          // 光晕 160-780
          final haloT = _span(160, 780, ms, Curves.easeOut);
          final haloScale = 0.94 + 0.06 * haloT;
          final haloY = -18.0 * (1 - haloT);

          // 字面扫光 430-810
          final glintT = _span(430, 810, ms, _glintCurve);
          final glintX = -0.4 + 1.52 * glintT;
          var glintOpacity = (glintT / 0.18).clamp(0.0, 1.0);
          if (glintT > 0.82) {
            glintOpacity *= (1 - (glintT - 0.82) / 0.18).clamp(0.0, 1.0);
          }

          // 下方细线 660-840
          final barT = _span(660, 840, ms, Curves.easeOut);

          return Opacity(
            opacity: veilOpacity,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.1),
                  radius: 1.05,
                  colors: [Color(0xFF0F1620), WeftTokens.bg],
                  stops: [0.0, 0.68],
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  return Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      // 远层网格
                      Positioned(
                        left: -260,
                        right: -260,
                        top: -220,
                        bottom: -220,
                        child: Opacity(
                          opacity: farOpacity,
                          child: Transform.translate(
                            offset: Offset(farX, 0),
                            child: const CustomPaint(painter: _GridPainter()),
                          ),
                        ),
                      ),
                      // 径向遮罩：网格往外淡出
                      const Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(0, -0.1),
                                radius: .92,
                                colors: [Colors.transparent, WeftTokens.bg],
                                stops: [0.38, 0.96],
                              ),
                            ),
                          ),
                        ),
                      ),
                      // 中层光轨
                      Positioned.fill(
                        child: Align(
                          alignment: const Alignment(0, -0.1),
                          child: Transform.translate(
                            offset: Offset(midX, 0),
                            child: Opacity(
                              opacity: midOpacity,
                              child: _Rail(width: width * 2.3),
                            ),
                          ),
                        ),
                      ),
                      // 光晕
                      Align(
                        alignment: const Alignment(0, -0.1),
                        child: Transform.translate(
                          offset: Offset(0, haloY),
                          child: Transform.scale(
                            scale: haloScale,
                            child: Opacity(opacity: haloT, child: const _Halo()),
                          ),
                        ),
                      ),
                      // 字标
                      Align(
                        alignment: Alignment.center,
                        child: Transform.translate(
                          offset: Offset(panX, 0),
                          child: Opacity(
                            opacity: panOpacity,
                            child: Transform.scale(
                              scale: pullScale,
                              child: Opacity(
                                opacity: stackOpacity,
                                child: Transform.translate(
                                  offset: Offset(0, stackY),
                                  child: _BrandStack(
                                    glintX: glintX,
                                    glintOpacity: glintOpacity,
                                    barScale: 0.2 + 0.8 * barT,
                                    barOpacity: barT,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 「澜影」两字 + 字面扫光 + 下方 64px 细线。
class _BrandStack extends StatelessWidget {
  const _BrandStack({
    required this.glintX,
    required this.glintOpacity,
    required this.barScale,
    required this.barOpacity,
  });

  /// 扫光横向位置，-0.4 → 1.12（按字标宽度计）。
  final double glintX;
  final double glintOpacity;
  final double barScale;
  final double barOpacity;

  static const double _wordWidth = 154;
  static const double _wordHeight = 92;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: _wordWidth,
          height: _wordHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: Center(
                  child: Transform.translate(
                    offset: const Offset(5, 0),
                    child: const Text(
                      '澜影',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 62,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 10,
                        height: 1.0,
                        decoration: TextDecoration.none,
                        shadows: [
                          Shadow(
                            color: Color(0x593DDC97),
                            blurRadius: 40,
                            offset: Offset(0, 10),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: _wordWidth * glintX,
                        top: -14,
                        bottom: -14,
                        width: 76,
                        child: Opacity(
                          opacity: glintOpacity,
                          child: ImageFiltered(
                            imageFilter: ui.ImageFilter.blur(
                              sigmaX: 6,
                              sigmaY: 6,
                            ),
                            child: const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    Colors.transparent,
                                    Color(0xCC7BEBBE),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Opacity(
          opacity: barOpacity,
          child: Transform.scale(
            scaleX: barScale,
            child: Container(
              width: 64,
              height: 2,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                gradient: const LinearGradient(
                  colors: [
                    Colors.transparent,
                    WeftTokens.accent,
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 远层网格：76px 间隔、青绿细线，越靠边越淡（外层另有径向遮罩）。
class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final vertical = Paint()
      ..color = const Color(0xFF3DDC97).withValues(alpha: 0.075)
      ..strokeWidth = 1;
    final horizontal = Paint()
      ..color = const Color(0xFF3DDC97).withValues(alpha: 0.05)
      ..strokeWidth = 1;
    const step = 76.0;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), vertical);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), horizontal);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) => false;
}

/// 光晕：440px 径向渐变圆。
class _Halo extends StatelessWidget {
  const _Halo();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 440,
      height: 440,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [Color(0x293DDC97), Color(0x0C3DDC97), Color(0x003DDC97)],
          stops: [0.0, 0.42, 0.68],
        ),
      ),
    );
  }
}

/// 中层光轨：1px 青绿横线（带 18px 光晕）。
class _Rail extends StatelessWidget {
  const _Rail({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: 1,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.transparent,
            Color(0x803DDC97),
            Color(0xD97BEBBE),
            Color(0x803DDC97),
            Colors.transparent,
          ],
        ),
        boxShadow: [BoxShadow(color: Color(0x593DDC97), blurRadius: 18)],
      ),
    );
  }
}
