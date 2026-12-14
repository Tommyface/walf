import 'package:material_ui/material_ui.dart';

/// 澜影设计令牌（深色）。
///
/// 与 `tokens.css` 逐值对应。旧版红黄令牌已退役，`design_tokens.dart` 只剩转发。
abstract final class WeftTokens {
  // ---------- 底色 ----------
  static const bg = Color(0xFF0B0E13);
  static const card = Color(0xFF161B23);
  static const text = Color(0xFFFFFFFF);
  static const muted = Color(0xFF8A93A3);

  /// 品牌青绿。只用于「当前状态」：选中、角标、主按钮、进度条。
  static const accent = Color(0xFF3DDC97);

  /// 进度条 / 填充色。与 accent 同值，语义分开是为了将来能单独调。
  static const fill = Color(0xFF3DDC97);

  /// 青绿填充上的文字色。深绿而非纯黑：纯黑在 #3DDC97 上对比度 11.8:1，
  /// 但视觉过硬；#06231A 是 9.4:1，仍过 AA。
  static const onFill = Color(0xFF06231A);

  /// 警告色。只用于缺集、降级提示，不参与品牌表达。
  static const warn = Color(0xFFFFB020);

  // ---------- 描边与层 ----------
  static const line = Color(0x13FFFFFF);
  static const chip = Color(0x14FFFFFF);
  static const progress = Color(0xE6FFFFFF);

  // ---------- 玻璃胶囊 ----------
  static const glassTop = Color(0xDB10151C);
  static const glassBottom = Color(0xCC0B0F15);
  static const glassBorder = Color(0x21FFFFFF);

  // ---------- 渐隐基色 ----------
  static const scrimTop = Color(0xFF0B0E13);

  // ---------- 兼容旧名 ----------
  // 200+ 处引用 DramaX.brand / cta，改名会牵动全站；保留同名常量指向新值。

  /// 旧名 `brand` → 品牌青绿。
  static const brand = accent;

  /// 旧名 `brand2` → accent 的亮阶。
  static const brand2 = Color(0xFF7BEBBE);

  /// 旧名 `cta` → 降级为警告橙，只用于「看全集」这类下一步动作。
  static const cta = warn;

  static const ctaText = Color(0xFF231A0C);
}

/// 澜影设计令牌（浅色）。
abstract final class WeftTokensLight {
  static const bg = Color(0xFFF4F6F9);
  static const card = Color(0xFFFFFFFF);
  static const text = Color(0xFF111620);
  static const muted = Color(0xFF5B6472);
  static const accent = Color(0xFF0E9268);
  static const fill = Color(0xFF3DDC97);
  static const onFill = Color(0xFF06231A);
  static const warn = Color(0xFFC07A00);
  static const line = Color(0x140F1826);
  static const chip = Color(0x0D101826);
  static const progress = Color(0xFF111620);
  static const glassTop = Color(0xEBFFFFFF);
  static const glassBottom = Color(0xF2F7F9FC);
  static const glassBorder = Color(0xFFFFFFFF);
  static const scrimTop = Color(0xFFF4F6F9);

  static const brand = accent;
  static const brand2 = Color(0xFF3DDC97);
  static const cta = warn;
  static const ctaText = Color(0xFFFFFFFF);
}

/// 字号阶梯。行高与字距逐值对应设计稿。
abstract final class WeftType {
  static const h1 = TextStyle(
    fontSize: 31,
    height: 36 / 31,
    letterSpacing: -0.8,
    fontWeight: FontWeight.w700,
  );

  static const title = TextStyle(
    fontSize: 16,
    height: 22 / 16,
    letterSpacing: -0.2,
    fontWeight: FontWeight.w600,
  );

  static const body = TextStyle(fontSize: 13.5, height: 19 / 13.5);

  static const small = TextStyle(fontSize: 12.5, height: 18 / 12.5);

  static const label = TextStyle(fontSize: 11, height: 15 / 11);

  static const tab = TextStyle(
    fontSize: 9.5,
    height: 13 / 9.5,
    letterSpacing: 0.2,
    fontWeight: FontWeight.w600,
  );
}
