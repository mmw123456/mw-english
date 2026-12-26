import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

/// 全局轻量信号：通知 keep-alive 页面重读库或切换外观主题。
class AppSignals {
  AppSignals._();

  /// 设置变更计数。
  static final ValueNotifier<int> settingsChanged = ValueNotifier<int>(0);

  /// 词库变更计数（导入词表、批量熟词快筛、恢复备份）。
  static final ValueNotifier<int> libraryChanged = ValueNotifier<int>(0);

  /// 外观主题（v0.15.0：日间 A 默认 / 夜间 D 专注）。
  static final ValueNotifier<ThemeMode> themeMode =
      ValueNotifier<ThemeMode>(ThemeMode.light);

  /// 设置写库成功后调用。
  static void settingsUpdated() => settingsChanged.value++;

  /// 自加词 / 词库 / 多词本变化后调用。
  static void libraryUpdated() => libraryChanged.value++;

  /// 切换并广播日/夜主题。
  static void setThemeMode(ThemeMode mode) {
    if (themeMode.value != mode) themeMode.value = mode;
  }
}
