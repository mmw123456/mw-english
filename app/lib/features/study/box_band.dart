import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../app/theme/box_colors.dart';
import '../../app/widgets/box_badge.dart';

/// 七档稳定度 / 箱位色带（兼容日间 A / 夜间 D）。
class BoxBand extends StatelessWidget {
  const BoxBand({required this.counts, super.key});

  final Map<int, int> counts;

  static const double gap = 2;
  static const double bandHeight = 10;
  static const double stubWidth = 6;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.of(context).isDark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: bandHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var b = 0; b <= BoxColors.topBox; b++) ...[
                  if (b > 0) const SizedBox(width: gap),
                  if ((counts[b] ?? 0) > 0)
                    Expanded(
                      flex: counts[b]!,
                      child: ColoredBox(
                        key: ValueKey('band-seg-$b'),
                        color: boxColor(b, dark: isDark),
                      ),
                    )
                  else
                    SizedBox(
                      width: stubWidth,
                      child: ColoredBox(
                        key: ValueKey('band-seg-$b'),
                        color: boxColor(b, dark: isDark),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: [
            for (var b = 0; b <= BoxColors.topBox; b++)
              _LegendItem(box: b, count: counts[b] ?? 0),
          ],
        ),
      ],
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.box, required this.count});

  final int box;
  final int count;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        BoxDot(box: box),
        const SizedBox(width: 4),
        Text(
          '${boxLabel(box)} · $count 词',
          style: AppTheme.numeric(
            text.labelSmall?.copyWith(
              fontSize: 12,
              color: p.textTertiary,
            ),
          ),
        ),
      ],
    );
  }
}
