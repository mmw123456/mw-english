import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'liquid_glass.dart';

/// 全局主题（v0.15.0 升级为 A+D 双色日间/夜间）。
///
/// - [AppTheme.light]：方向 A 纸墨液态玻璃（默认）
/// - [AppTheme.dark]：方向 D 静谧暗墨专注（设置页切换）
///
/// 硬约束：只用本地全量 `NotoSansSC` 400/700 OTF，零外链字体；
/// 夜间主按钮固定琥珀橙底 `#FF7847` + 深墨字 `#0F1115`（7.23:1，禁白字 2.62:1）。
class AppTheme {
  const AppTheme._();

  static const String fontFamily = 'NotoSansSC';

  /// 内容卡圆角（全站统一）。
  static const double cardRadius = 18;

  /// 等宽数字特性（只用已打包思源黑体 `tnum`，不加字体文件）。
  static const List<FontFeature> tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  /// 给数字文本套等宽。
  static TextStyle numeric(TextStyle? base) =>
      (base ?? const TextStyle()).copyWith(fontFeatures: tabular);

  /// 日间 A：纸墨液态玻璃（默认）。
  static final ThemeData light = _build(AppPalette.light);

  /// 夜间 D：静谧暗墨专注。
  static final ThemeData dark = _build(AppPalette.dark);

  static ThemeData _build(AppPalette p) {
    final isDark = p.isDark;
    final scheme = isDark
        ? ColorScheme.dark(
            primary: p.primaryBtnBg,
            onPrimary: p.primaryBtnFg,
            secondary: p.textPrimary,
            onSecondary: p.background,
            error: p.wrongPink,
            onError: p.background,
            surface: p.background,
            onSurface: p.textPrimary,
            onSurfaceVariant: p.textSecondary,
            outline: p.divider,
            outlineVariant: p.divider,
            surfaceTint: Colors.transparent,
          )
        : ColorScheme.light(
            primary: LiquidGlass.ink,
            onPrimary: LiquidGlass.paper,
            secondary: LiquidGlass.ink,
            onSecondary: LiquidGlass.paper,
            error: LiquidGlass.wrongPink,
            onError: LiquidGlass.paper,
            surface: LiquidGlass.paper,
            onSurface: LiquidGlass.ink,
            onSurfaceVariant: LiquidGlass.textSecondary,
            outline: AppColors.divider,
            outlineVariant: AppColors.divider,
            surfaceTint: Colors.transparent,
          );

    final base = ThemeData(
      useMaterial3: true,
      brightness: isDark ? Brightness.dark : Brightness.light,
      colorScheme: scheme,
      fontFamily: fontFamily,
      extensions: <ThemeExtension<dynamic>>[p],
    );

    final filledBg = isDark ? p.primaryBtnBg : LiquidGlass.ink;
    final filledFg = isDark ? p.primaryBtnFg : LiquidGlass.paper;

    return base.copyWith(
      scaffoldBackgroundColor: p.background,
      canvasColor: p.background,
      dividerColor: p.divider,
      splashFactory: InkSparkle.splashFactory,
      textTheme: _textTheme(base.textTheme, p),
      iconTheme: IconThemeData(color: p.textPrimary),
      appBarTheme: AppBarTheme(
        backgroundColor: p.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        foregroundColor: p.textPrimary,
        systemOverlayStyle:
            isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: p.textPrimary,
          letterSpacing: 0.2,
        ),
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: p.textPrimary,
        ),
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 14,
          color: p.textSecondary,
          height: 1.55,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: filledBg,
          foregroundColor: filledFg,
          disabledBackgroundColor: p.surfaceMuted,
          disabledForegroundColor: p.textDisabled,
          minimumSize: const Size.fromHeight(54),
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.textPrimary,
          minimumSize: const Size.fromHeight(54),
          side: BorderSide(color: p.divider),
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.textSecondary,
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w400,
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return isDark ? p.primaryBtnFg : p.background;
          }
          return p.textTertiary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return isDark ? p.ringOrange : p.textPrimary;
          }
          return p.surfaceMuted;
        }),
        trackOutlineColor: WidgetStateProperty.all(p.divider),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return isDark ? p.ringOrange : p.textPrimary;
          }
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.all(
          isDark ? p.primaryBtnFg : p.background,
        ),
        side: BorderSide(color: p.textTertiary, width: 1.5),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark ? p.surfaceElevated : LiquidGlass.ink,
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 14,
          color: isDark ? p.textPrimary : LiquidGlass.paper,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: isDark ? p.ringOrange : LiquidGlass.ink,
        linearTrackColor: p.divider,
      ),
      dividerTheme: DividerThemeData(
        color: p.divider,
        thickness: 0.5,
        space: 0.5,
      ),
    );
  }

  /// 全 App 一套字阶（包里只有 400 / 700，中间档一律不写）。
  static TextTheme _textTheme(TextTheme base, AppPalette p) {
    TextStyle style(
      double size,
      FontWeight weight, {
      double? height,
      Color? color,
      double? spacing,
    }) {
      return TextStyle(
        fontFamily: fontFamily,
        fontSize: size,
        fontWeight: weight,
        height: height,
        color: color ?? p.textPrimary,
        letterSpacing: spacing,
      );
    }

    return base.copyWith(
      displayLarge: style(44, FontWeight.w700, height: 1.1, spacing: -0.5),
      displayMedium: style(36, FontWeight.w700, height: 1.15, spacing: -0.4),
      displaySmall: style(36, FontWeight.w700, height: 1.15, spacing: -0.5),
      headlineLarge: style(30, FontWeight.w700, height: 1.2, spacing: -0.3),
      headlineMedium: style(26, FontWeight.w700, height: 1.25),
      headlineSmall: style(24, FontWeight.w700, height: 1.3),
      titleLarge: style(20, FontWeight.w700, height: 1.35),
      titleMedium: style(16, FontWeight.w700, height: 1.45),
      titleSmall: style(14, FontWeight.w700, height: 1.4),
      bodyLarge: style(
        16,
        FontWeight.w400,
        height: 1.4,
        color: p.textSecondary,
      ),
      bodyMedium: style(16, FontWeight.w400, height: 1.45),
      bodySmall: style(
        13,
        FontWeight.w400,
        height: 1.55,
        color: p.textSecondary,
      ),
      labelLarge: style(16, FontWeight.w700, height: 1.25),
      labelMedium: style(
        13,
        FontWeight.w400,
        height: 1.3,
        color: p.textSecondary,
      ),
      labelSmall: style(
        12,
        FontWeight.w400,
        height: 1.3,
        color: p.textTertiary,
      ),
    );
  }
}
