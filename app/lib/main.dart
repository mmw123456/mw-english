import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/app_signals.dart';
import 'app/theme/app_colors.dart';
import 'data/dao/settings_dao.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  var isDark = false;
  try {
    final mode = await const SettingsDao().themeMode();
    AppSignals.setThemeMode(mode);
    isDark = mode == ThemeMode.dark;
  } catch (_) {
    // 读设置失败时默认日间 A 纸墨主题，不阻断启动。
  }

  final palette = isDark ? AppPalette.dark : AppPalette.light;
  final iconBrightness = isDark ? Brightness.light : Brightness.dark;
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: iconBrightness,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: palette.background,
      systemNavigationBarIconBrightness: iconBrightness,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );

  runApp(const MwEnglishApp());
}
