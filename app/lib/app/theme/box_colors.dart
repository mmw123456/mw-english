import 'package:material_ui/material_ui.dart';

import '../../app/app_defaults.dart';
import 'liquid_glass.dart';

/// 七档稳定度 / 箱位色彩系统（v0.7.7，v0.15.0 兼容夜间 D 暗底）。
///
/// 箱位 → 颜色是一张定死的表，纯函数 [boxColor] 直接给测试断言：
///
/// | 档位 | 间隔 | 颜色 |
/// |---|---|---|
/// | 0 | 新词 / 未进调度 | 墨 35% 灰（夜间 D 为浅灰 45%） |
/// | 1 | 1 天 | 粉 `#FF2E7E` |
/// | 2 | 2 天 | 紫 `#8B5CFF` |
/// | 3 | 4 天 | 蓝 `#2E4BFF` |
/// | 4 | 7 天 | 橙 `#E8490F`（与日间首页进度环同一支） |
/// | 5 | 15 天 | 深橙 `#C43A06` |
/// | 6 | 30 天 / 已掌握 | 薄荷 `#2BD9A0` |
class BoxColors {
  const BoxColors._();

  /// 箱 0 的点色：墨 35%（日间 A）。
  static const Color newWord = Color(0x590B0C10);

  /// 箱 0 的点色（夜间 D）：纸白 45%，暗底上清晰可辨。
  static const Color newWordDark = Color(0x73ECEAE4);

  /// 箱 1–5 的点色，键即箱位。
  static const Map<int, Color> ladder = <int, Color>{
    1: Color(0xFFFF2E7E), // 粉
    2: Color(0xFF8B5CFF), // 紫
    3: Color(0xFF2E4BFF), // 蓝
    4: Color(0xFFE8490F), // 橙（= AppColors.ringOrange）
    5: Color(0xFFC43A06), // 深橙
  };

  /// 箱 6（已掌握）的点色：薄荷。
  static const Color mastered = Color(0xFF2BD9A0);

  /// 最高箱位。与 `AppDefaults.boxIntervals` 的最后一项对齐（30 天）。
  static int get topBox => AppDefaults.boxIntervals.length - 1;

  /// 不带透明度的底色。徽章的淡底由它算。
  static Color solid(int box, {bool dark = false}) {
    if (box <= 0) return dark ? const Color(0xFFECEAE4) : LiquidGlass.ink;
    if (box >= topBox) return mastered;
    return ladder[box] ?? mastered;
  }
}

/// 箱位 → 色点颜色（纯函数，默认日间 A，测试直接断言）。
Color boxColor(int box, {bool dark = false}) {
  if (box <= 0) return dark ? BoxColors.newWordDark : BoxColors.newWord;
  if (box >= BoxColors.topBox) return BoxColors.mastered;
  return BoxColors.ladder[box] ?? BoxColors.mastered;
}

/// 箱位 → 淡底（徽章底、会话页标签底）。
Color boxTint(int box, {bool dark = false}) =>
    BoxColors.solid(box, dark: dark).withValues(alpha: dark ? 0.20 : 0.15);

/// 箱位 → 徽章文字。箱 0 写「新词」，其余写「箱 N」。
String boxLabel(int box) => box <= 0 ? '新词' : '箱 $box';
