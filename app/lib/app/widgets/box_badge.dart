import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/box_colors.dart';

/// 8px 实心色点（兼容日间 A / 夜间 D）。
class BoxDot extends StatelessWidget {
  const BoxDot({required this.box, this.size = 8, super.key});

  final int box;
  final double size;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.of(context).isDark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: boxColor(box, dark: isDark),
        shape: BoxShape.circle,
      ),
    );
  }
}

/// 箱位 / 稳定度档位徽章（日间墨字，夜间纸白字）。
class BoxBadge extends StatelessWidget {
  const BoxBadge({required this.box, super.key});

  final int box;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: boxTint(box, dark: p.isDark),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BoxDot(box: box),
          const SizedBox(width: 5),
          Text(
            boxLabel(box),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                  color: p.textPrimary,
                ),
          ),
        ],
      ),
    );
  }
}
