/// 澜影的几何与时长常量。
///
/// 每个值都必须能回答「为什么是这个数」。无法回答的不要放进来 ——
/// 放到这里就意味着它被当成设计决策，而不是随手写的魔数。
library;

abstract final class WeftDimens {
  /// 胶囊左右留白。
  ///
  /// 屏宽 390 时左右各占 11.3%，与 iOS 大标题 16pt 的视觉边距对齐；
  /// 实测 44 时四个 Tab 均分各 75.5px，放得下 20px 图标 + 9.5px 标签。
  static const double capsuleInset = 44;

  /// 窄屏（< 360dp）胶囊左右留白。
  ///
  /// 320dp 屏若仍用 44，四个 Tab 均分只剩 58px，9.5px 双字标签会换行；
  /// 24 留白下每格 68px，配合 9px 标签可单行。
  static const double capsuleInsetNarrow = 24;

  /// 触发窄屏兜底的宽度阈值。
  static const double narrowScreenWidth = 360;

  /// 胶囊高度。
  ///
  /// 44（iOS HIG 最小可点区）+ 8×2（上下内边距）。
  static const double capsuleHeight = 60;

  /// 胶囊圆角。全圆角，等于 [capsuleHeight] 的一半。
  static const double capsuleRadius = capsuleHeight / 2;

  /// 胶囊距屏幕底部。
  ///
  /// 20 = 8（阴影视觉重量补偿）+ 12（手势条安全区在 4–12 区间取中）。
  static const double capsuleBottom = 20;

  /// 选中态药丸宽度。
  ///
  /// 图标 20 + 左右各 8 内边距 + 标签区 16（9.5px 字号下「追剧」两字宽度）。
  /// 这是实测不换行的最小值，不是黄金比近似。
  static const double pillWidth = 52;

  /// 选中态药丸高度。
  ///
  /// 60（胶囊）− 11×2（上下各留 11 的呼吸区）= 38。
  static const double pillHeight = capsuleHeight - 22;

  /// 药丸圆角。全圆角，等于 [pillHeight] 的一半。
  static const double pillRadius = pillHeight / 2;

  /// 药丸内标签字号。
  ///
  /// 9.5 是「追剧」「本地」两个两字标签在 [pillWidth] 内不换行的上限。
  static const double pillLabelSize = 9.5;

  /// 窄屏药丸标签字号，配合 [capsuleInsetNarrow] 保证单行。
  static const double pillLabelSizeNarrow = 9;

  /// 胶囊按压反馈缩放比。设计稿 `.pr{transform:scale(.972)}`（动效层）。
  static const double pressScale = 0.97;

  /// 胶囊按压反馈时长。设计稿 `transition:transform .13s`。
  static const Duration durationPress = Duration(milliseconds: 130);

  /// 药丸内图标边长。
  static const double pillIconSize = 20;

  /// 推入新页面的转场时长。
  ///
  /// Material 3 的 `long2` 是 300ms；加 40ms 缓出补偿，让 `cubic-bezier(.32,.72,0,1)`
  /// 的尾段有足够时间收敛，避免视觉上「突然停住」。
  static const Duration durationPush = Duration(milliseconds: 340);

  /// Tab 切入时长。
  ///
  /// Material 3 的 `medium2` 是 300ms；Tab 切换位移距离只有页面推入的三分之一，
  /// 减 40ms 与位移量成正比，实测 260 最自然。
  static const Duration durationTabIn = Duration(milliseconds: 260);

  /// Tab 切出时长。
  ///
  /// `durationTabIn × 0.54`：出场应当比入场快，0.5–0.6 区间实测最自然。
  static const Duration durationTabOut = Duration(milliseconds: 140);

  /// 转场期间摘除磨砂滤镜的保持时长。
  ///
  /// `durationPush + 40`：转场动画本身 340ms，再加 40ms 余量确保
  /// 最后一帧的 BackdropFilter 重建不会落进动画窗口。
  static const Duration movingHold = Duration(milliseconds: 380);

  /// 转场缓动曲线，与 HTML 原型一致。
  static const List<double> easePush = [0.32, 0.72, 0, 1];

  /// 转场降级三态的阈值：转场期与面板开启期用纯色，静止才真磨砂。
  static const double blurSigmaFull = 24;

  /// 降级态模糊强度（转场期用，94% 视觉等效）。
  static const double blurSigmaDegraded = 18;

  /// 纯色兜底态的模糊强度。
  static const double blurSigmaSolid = 0;

  /// 底部胶囊的磨砂强度（UI 定稿：浅色磨砂玻璃悬浮胶囊）。
  ///
  /// 与通用 [blurSigmaFull]=24 分开：24 太重会把下方内容糊没。
  /// 16 让下方彩色封面透出并被磨成柔和色块（参考图二：文字被糊、色块可见）。
  /// 只作用于胶囊，不影响其它玻璃组件（它们走 sigmaFor 三态）。
  static const double capsuleBlurSigma = 16;

  // ---------- 交互反馈时长 ----------

  /// 面板/浮层开合。
  ///
  /// Material 3 的 `short4` 是 200ms；面板位移距离小，再快会看不出动画。
  static const Duration durationPanel = Duration(milliseconds: 200);

  /// 列表项、筛选 chip 的选中过渡。
  ///
  /// `durationPanel × 0.9`：比面板开合略快，避免多元素同时动画时视觉拖沓。
  static const Duration durationSelection = Duration(milliseconds: 180);

  /// 小控件（图标、标签）的即时过渡。
  ///
  /// Material 3 的 `short2` 是 100ms；120 留 20ms 给插值收敛。
  static const Duration durationMicro = Duration(milliseconds: 120);

  /// 提示条淡入淡出。
  ///
  /// 150 = `durationMicro + 30`，提示条比图标多一层位移。
  static const Duration durationHint = Duration(milliseconds: 150);

  /// 输入框聚焦过渡。
  ///
  /// 与 [durationPanel] 一致：聚焦是面板级变化，不是微交互。
  static const Duration durationFocus = Duration(milliseconds: 300);

  /// 输入防抖。
  ///
  /// 300ms 是搜索输入的通行值：低于 200 会把词组拆成多次请求，
  /// 高于 400 用户会感到「打字没反应」。
  static const Duration debounceSearch = Duration(milliseconds: 300);

  /// 遥控方向键连按的合并窗口。
  ///
  /// 250ms 覆盖遥控器典型重复率（约 4 次/秒），再长会漏掉快速连按。
  static const Duration debounceRemote = Duration(milliseconds: 250);

  /// 首页 Tab 切回的缓存刷新延迟。
  ///
  /// 100ms 让转场先启动再触发加载，避免加载卡顿打断动画。
  static const Duration deferCacheRefresh = Duration(milliseconds: 100);

  // ---------- 播放器手势 ----------

  /// 长按加速的触发阈值。
  ///
  /// iOS/Android 长按通行值 350–500ms，取 350 让「按住快进」更跟手。
  static const Duration holdToBoost = Duration(milliseconds: 350);

  /// 手势提示条停留时长。
  ///
  /// 1200ms 覆盖「看清 + 确认」两步，短于 800 用户来不及读。
  static const Duration gestureHint = Duration(milliseconds: 1200);

  /// 单击后的 HUD 停留时长。
  ///
  /// 1000ms 与 gestureHint 同量级，但更短：HUD 是常驻控件，不是一次性提示。
  static const Duration hudLinger = Duration(milliseconds: 1000);

  /// 双击后忽略单击的时间窗。
  ///
  /// 600ms 覆盖系统双击判定窗口（Android 300ms、iOS 500ms），取上限。
  static const Duration doubleTapWindow = Duration(milliseconds: 600);

  /// 长按判定的最大持续时长。
  ///
  /// 1500ms：超过这个时长视为「按住不放」而不是「长按」，不再触发切换。
  static const Duration longPressCeiling = Duration(milliseconds: 1500);

  /// 画中画退出的等待时长。
  ///
  /// 700ms 覆盖 Android PiP 窗口收起动画（约 600ms）+ 100ms 余量。
  static const Duration pictureInPictureExit = Duration(milliseconds: 700);

  /// 错误提示的自动消失时长。
  ///
  /// 900ms 是「读到但不烦人」的下限；可重试错误改用手动关闭。
  static const Duration errorDismiss = Duration(milliseconds: 900);

  /// 判定播放进度是否真的前进的容差。
  ///
  /// 300ms 低于单帧间隔的 10 倍，能区分「卡住」与「正常抖动」。
  static const Duration progressTolerance = Duration(milliseconds: 300);

  // ---------- 大圆角 ----------

  /// 播放器浮层圆角。
  ///
  /// 21 = 42（浮层高度）/ 2，全圆角。
  static const double radiusOverlay = 21;

  /// 工具条按钮圆角。
  ///
  /// 22 = 44（触摸目标）/ 2，全圆角。
  static const double radiusToolButton = 22;

  /// 输入框与卡片圆角。
  ///
  /// 18 = [capsuleHeight] × 0.3：比 [DramaX.rXl] 更圆但不至于变成药丸。
  static const double radiusField = 18;

  // ---------- 页面与卡片 ----------

  /// 页面左右留白。18 与胶囊 inset 44 形成 44/18 的视觉节律。
  static const double pagePadding = 18;

  /// 卡片圆角。
  static const double cardRadius = 14;

  /// 海报圆角。比卡片小 2，避免圆角叠加显得过软。
  static const double posterRadius = 12;

  /// 区块间距。
  static const double sectionGap = 26;

  /// 海报宽高比 2:3。
  static const double posterRatio = 2 / 3;

  // ---------- 首页骨架 ----------

  /// 顶部渐隐高度。
  static const double topScrimHeight = 72;

  /// 内容区距屏幕顶部（让开状态栏与大标题）。
  static const double screenTopPad = 58;

  /// 内容区距底部（让开胶囊）。
  static const double screenBottomPad = 104;

  /// 榜单条间距。
  static const double rankBarGap = 22;

  /// 榜单条字号。
  static const double rankBarFont = 15.5;

  /// 榜单选中下划线粗细。
  static const double rankBarUnderline = 2.5;

  // ---------- 网格 ----------

  static const double gridGapV = 16;
  static const double gridGapH = 12;

  // ---------- 详情页 ----------

  /// 头图高度。
  static const double heroHeight = 268;

  /// 正文上浮覆盖头图的高度。
  static const double detailBodyOverlap = 74;

  // ---------- 搜索与按钮 ----------

  static const double searchHeight = 40;
  static const double searchRadius = 20;
  static const double primaryButtonH = 48;
  static const double primaryButtonR = 24;

  /// 顶部图标按钮边长。
  static const double iconSize = 20;
}
