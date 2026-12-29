import 'package:material_ui/material_ui.dart';

import 'liquid_glass.dart';

/// A+D 双色语义调色板（v0.15.0）。
///
/// - **日间 A（纸墨液态玻璃，默认）**：底 `#F3F2EE` / 卡 `#FAF9F5` / 墨 `#0B0C10`
///   （18.55:1）/ 次墨 70%（7.28:1）/ 进度橙 `#E8490F`（主按钮 12% 橙 tint 玻璃 + 墨字 15.05:1，禁橙底白字）。
/// - **夜间 D（静谧暗墨专注）**：底 `#0F1115` / 卡 `#181B22` / 纸白 `#ECEAE4`
///   （14.32:1）/ 次字 `#A8ADB8`（7.66:1）/ 琥珀橙 `#FF7847`（主按钮深墨字 `#0F1115` 7.23:1，禁白字 2.62:1）。
///
/// 挂在 `ThemeData.extensions` 上，页面统一通过 `AppColors.of(context)` 读取。
/// 保留原有 [AppColors] 静态日间常量，保证历史断言与纯函数测试零破坏。
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceMuted,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.textDisabled,
    required this.divider,
    required this.starred,
    required this.accentBlue,
    required this.ringOrange,
    required this.ringTrack,
    required this.primaryBtnBg,
    required this.primaryBtnFg,
    required this.primaryBtnBorder,
    required this.heatmapEmpty,
    required this.heatmapTodayBorder,
    required this.wrongPink,
    required this.glassBase,
    required this.glassRim,
    required this.glassTintAlpha,
    required this.glassSelectedAlpha,
    required this.rateAgainBg,
    required this.rateAgainBorder,
    required this.rateHardBg,
    required this.rateHardBorder,
    required this.rateGoodBg,
    required this.rateGoodBorder,
    required this.rateEasyBg,
    required this.rateEasyBorder,
    required this.confBg,
    required this.confFg,
  });

  final bool isDark;
  final Color background;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceMuted;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color textDisabled;
  final Color divider;
  final Color starred;
  final Color accentBlue;
  final Color ringOrange;
  final Color ringTrack;
  final Color primaryBtnBg;
  final Color primaryBtnFg;
  final Color primaryBtnBorder;
  final Color heatmapEmpty;
  final Color heatmapTodayBorder;
  final Color wrongPink;
  final Color glassBase;
  final Color glassRim;
  final double glassTintAlpha;
  final double glassSelectedAlpha;
  final Color rateAgainBg;
  final Color rateAgainBorder;
  final Color rateHardBg;
  final Color rateHardBorder;
  final Color rateGoodBg;
  final Color rateGoodBorder;
  final Color rateEasyBg;
  final Color rateEasyBorder;
  final Color confBg;
  final Color confFg;

  /// 日间 A：纸墨液态玻璃（默认）。
  static const AppPalette light = AppPalette(
    isDark: false,
    background: LiquidGlass.paper,
    surface: AppColors.surface,
    surfaceElevated: Color(0xFFFFFFFF),
    surfaceMuted: AppColors.surfaceMuted,
    textPrimary: LiquidGlass.ink,
    textSecondary: LiquidGlass.textSecondary,
    textTertiary: AppColors.textTertiary,
    textDisabled: LiquidGlass.textDisabled,
    divider: AppColors.divider,
    starred: AppColors.starred,
    accentBlue: AppColors.accentBlue,
    ringOrange: AppColors.ringOrange,
    ringTrack: Color(0x1A0B0C10),
    // 12% 橙 tint 玻璃 + 墨字（禁橙底白字 3.90:1）
    primaryBtnBg: Color(0x1FE8490F),
    primaryBtnFg: LiquidGlass.ink,
    primaryBtnBorder: Color(0x57E8490F),
    heatmapEmpty: AppColors.heatmapEmpty,
    heatmapTodayBorder: AppColors.heatmapTodayBorder,
    // 提升日间错误色对比度至 WCAG AA (>5.5:1，原 #FF2E7E 仅 3.35:1)
    wrongPink: Color(0xFFC91C60),
    glassBase: Colors.white,
    glassRim: Colors.white,
    glassTintAlpha: LiquidGlass.tint,
    glassSelectedAlpha: LiquidGlass.tintSelected,
    rateAgainBg: Color(0x1CFF2E7E),
    rateAgainBorder: Color(0x4DFF2E7E),
    rateHardBg: Color(0x1CE8490F),
    rateHardBorder: Color(0x4DE8490F),
    rateGoodBg: Color(0x1A2E4BFF),
    rateGoodBorder: Color(0x472E4BFF),
    rateEasyBg: Color(0x262BD9A0),
    rateEasyBorder: Color(0x612BD9A0),
    confBg: Color(0x1FFF2E7E),
    confFg: Color(0xFFB81256),
  );

  /// 夜间 D：静谧暗墨专注。
  static const AppPalette dark = AppPalette(
    isDark: true,
    background: Color(0xFF0F1115),
    surface: Color(0xFF181B22),
    surfaceElevated: Color(0xFF1E222B),
    surfaceMuted: Color(0x14ECEAE4),
    textPrimary: Color(0xFFECEAE4),
    textSecondary: Color(0xFFA8ADB8),
    textTertiary: Color(0xFF9399A6),
    textDisabled: Color(0x66ECEAE4),
    divider: Color(0x1FECEAE4),
    starred: Color(0xFFE6B65C),
    accentBlue: Color(0xFF5C7CFA),
    ringOrange: Color(0xFFFF7847),
    ringTrack: Color(0x1FECEAE4),
    // 实色琥珀橙 + 深墨字 #0F1115（7.23:1，禁白字 2.62:1）
    primaryBtnBg: Color(0xFFFF7847),
    primaryBtnFg: Color(0xFF0F1115),
    primaryBtnBorder: Color(0x00000000),
    heatmapEmpty: Color(0x14ECEAE4),
    heatmapTodayBorder: Color(0xB3ECEAE4),
    wrongPink: Color(0xFFFF5C99),
    glassBase: Color(0xFFECEAE4),
    glassRim: Color(0xFFECEAE4),
    glassTintAlpha: 0.07,
    glassSelectedAlpha: 0.18,
    rateAgainBg: Color(0x26FF5C99),
    rateAgainBorder: Color(0x59FF5C99),
    rateHardBg: Color(0x26FF7847),
    rateHardBorder: Color(0x59FF7847),
    rateGoodBg: Color(0x295C7CFA),
    rateGoodBorder: Color(0x615C7CFA),
    rateEasyBg: Color(0x2438E4AE),
    rateEasyBorder: Color(0x5938E4AE),
    confBg: Color(0x29FF7847),
    confFg: Color(0xFFFF9A73),
  );

  @override
  AppPalette copyWith({bool? isDark, Color? wrongPink, Color? ringOrange}) =>
      AppPalette(
        isDark: isDark ?? this.isDark,
        background: background,
        surface: surface,
        surfaceElevated: surfaceElevated,
        surfaceMuted: surfaceMuted,
        textPrimary: textPrimary,
        textSecondary: textSecondary,
        textTertiary: textTertiary,
        textDisabled: textDisabled,
        divider: divider,
        starred: starred,
        accentBlue: accentBlue,
        ringOrange: ringOrange ?? this.ringOrange,
        ringTrack: ringTrack,
        primaryBtnBg: primaryBtnBg,
        primaryBtnFg: primaryBtnFg,
        primaryBtnBorder: primaryBtnBorder,
        heatmapEmpty: heatmapEmpty,
        heatmapTodayBorder: heatmapTodayBorder,
        wrongPink: wrongPink ?? this.wrongPink,
        glassBase: glassBase,
        glassRim: glassRim,
        glassTintAlpha: glassTintAlpha,
        glassSelectedAlpha: glassSelectedAlpha,
        rateAgainBg: rateAgainBg,
        rateAgainBorder: rateAgainBorder,
        rateHardBg: rateHardBg,
        rateHardBorder: rateHardBorder,
        rateGoodBg: rateGoodBg,
        rateGoodBorder: rateGoodBorder,
        rateEasyBg: rateEasyBg,
        rateEasyBorder: rateEasyBorder,
        confBg: confBg,
        confFg: confFg,
      );

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    if (t <= 0) return this;
    if (t >= 1) return other;
    return AppPalette(
      isDark: t < 0.5 ? isDark : other.isDark,
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      textDisabled: Color.lerp(textDisabled, other.textDisabled, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      starred: Color.lerp(starred, other.starred, t)!,
      accentBlue: Color.lerp(accentBlue, other.accentBlue, t)!,
      ringOrange: Color.lerp(ringOrange, other.ringOrange, t)!,
      ringTrack: Color.lerp(ringTrack, other.ringTrack, t)!,
      primaryBtnBg: Color.lerp(primaryBtnBg, other.primaryBtnBg, t)!,
      primaryBtnFg: Color.lerp(primaryBtnFg, other.primaryBtnFg, t)!,
      primaryBtnBorder: Color.lerp(primaryBtnBorder, other.primaryBtnBorder, t)!,
      heatmapEmpty: Color.lerp(heatmapEmpty, other.heatmapEmpty, t)!,
      heatmapTodayBorder: Color.lerp(heatmapTodayBorder, other.heatmapTodayBorder, t)!,
      wrongPink: Color.lerp(wrongPink, other.wrongPink, t)!,
      glassBase: Color.lerp(glassBase, other.glassBase, t)!,
      glassRim: Color.lerp(glassRim, other.glassRim, t)!,
      glassTintAlpha: glassTintAlpha + (other.glassTintAlpha - glassTintAlpha) * t,
      glassSelectedAlpha:
          glassSelectedAlpha + (other.glassSelectedAlpha - glassSelectedAlpha) * t,
      rateAgainBg: Color.lerp(rateAgainBg, other.rateAgainBg, t)!,
      rateAgainBorder: Color.lerp(rateAgainBorder, other.rateAgainBorder, t)!,
      rateHardBg: Color.lerp(rateHardBg, other.rateHardBg, t)!,
      rateHardBorder: Color.lerp(rateHardBorder, other.rateHardBorder, t)!,
      rateGoodBg: Color.lerp(rateGoodBg, other.rateGoodBg, t)!,
      rateGoodBorder: Color.lerp(rateGoodBorder, other.rateGoodBorder, t)!,
      rateEasyBg: Color.lerp(rateEasyBg, other.rateEasyBg, t)!,
      rateEasyBorder: Color.lerp(rateEasyBorder, other.rateEasyBorder, t)!,
      confBg: Color.lerp(confBg, other.confBg, t)!,
      confFg: Color.lerp(confFg, other.confFg, t)!,
    );
  }
}

/// 纸底调色板（v0.7.0 起为日间 A 默认值；v0.15.0 新增 [AppColors.of] 支持 A+D 双色）。
///
/// 静态常量保留日间 A 的确切色值，确保既有测试和纯函数零回归；
/// UI 渲染一律优先走 `AppColors.of(context)` 以响应夜间 D 切换。
class AppColors {
  const AppColors._();

  /// 从当前 BuildContext 读取日间 A / 夜间 D 动态调色板。
  static AppPalette of(BuildContext context) {
    final ext = Theme.of(context).extension<AppPalette>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark
        ? AppPalette.dark
        : AppPalette.light;
  }

  /// 页面底色 = 纸。
  static const Color background = LiquidGlass.paper;

  /// 纸面卡：比纸再亮一点点，靠这一点亮度和 0.5px 描边跟底分开。
  static const Color surface = Color(0xFFFAF9F5);

  /// 次级面：未选中的控件、内嵌块、遮盖占位条。墨 8%。
  static const Color surfaceMuted = Color(0x140B0C10);

  /// 主文字 = 墨。
  static const Color textPrimary = LiquidGlass.ink;

  /// 次文字：墨 70%（纸上 7.08:1）。
  static const Color textSecondary = LiquidGlass.textSecondary;

  /// 三级文字：墨 62%（纸上 5.33:1）。
  static const Color textTertiary = Color(0x9E0B0C10);

  /// 强调色。
  static const Color accent = LiquidGlass.ink;

  /// 分隔线、描边。墨 12%。
  static const Color divider = Color(0x1F0B0C10);

  /// 星标：深琥珀。
  static const Color starred = Color(0xFF9A6B00);

  /// 进度蓝（学习热力图单色阶）。
  static const Color accentBlue = Color(0xFF2E4BFF);

  /// 进度橙（首页进度环填充 +「开始学习」按钮 tint）。
  static const Color ringOrange = Color(0xFFE8490F);

  /// 热力图空格底色：墨 5%。
  static const Color heatmapEmpty = Color(0x0D0B0C10);

  /// 热力图「今天」那格的描边：墨 60%，1.5px。
  static const Color heatmapTodayBorder = Color(0x990B0C10);
}
