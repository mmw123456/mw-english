import 'package:material_ui/material_ui.dart';

import '../../data/models/word_example.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// 一条例句：英文原句（目标词加粗）+ 中文译文。
class ExampleLine extends StatelessWidget {
  const ExampleLine({
    required this.example,
    this.dense = false,
    this.masked = false,
    this.onReveal,
    super.key,
  });

  final WordExample example;
  final bool dense;
  final bool masked;
  final VoidCallback? onReveal;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final enStyle = (dense ? text.bodySmall : text.bodyMedium)?.copyWith(
      color: p.textPrimary,
      height: dense ? 1.5 : 1.65,
    );
    final zhStyle = (dense ? text.labelSmall : text.bodySmall)?.copyWith(
      color: p.textSecondary,
      height: dense ? 1.45 : 1.55,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              for (final span in example.spans)
                TextSpan(
                  text: span.text,
                  style: span.bold
                      ? enStyle?.copyWith(fontWeight: FontWeight.w700)
                      : enStyle,
                ),
            ],
          ),
        ),
        SizedBox(height: dense ? 2 : 4),
        if (masked)
          GestureDetector(
            onTap: onReveal,
            behavior: HitTestBehavior.opaque,
            child: Text(
              '点一下显示中文',
              style: zhStyle?.copyWith(color: p.textTertiary),
            ),
          )
        else
          Text(example.zh, style: zhStyle),
      ],
    );
  }
}

/// 详情页的「例句」区块。
class ExampleSection extends StatelessWidget {
  const ExampleSection({
    required this.examples,
    this.maskedOf,
    this.onReveal,
    super.key,
  });

  final List<WordExample> examples;
  final bool Function(int index)? maskedOf;
  final void Function(int index)? onReveal;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Container(
      key: const ValueKey('detail-examples'),
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.all(Radius.circular(AppTheme.cardRadius)),
        border: Border.fromBorderSide(
          BorderSide(color: p.divider, width: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '例句',
            style: text.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: p.textTertiary,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 12),
          if (examples.isEmpty)
            Text(
              '暂无例句',
              key: const ValueKey('detail-no-example'),
              style: text.bodySmall?.copyWith(color: p.textTertiary),
            )
          else ...[
            for (var i = 0; i < examples.length; i++) ...[
              if (i > 0) const SizedBox(height: 14),
              ExampleLine(
                key: ValueKey('detail-example-$i'),
                example: examples[i],
                masked: maskedOf?.call(i) ?? false,
                onReveal: onReveal == null ? null : () => onReveal!(i),
              ),
            ],
            const SizedBox(height: 14),
            Text(
              kExampleAttribution,
              key: const ValueKey('detail-example-source'),
              style: text.labelSmall?.copyWith(color: p.textTertiary),
            ),
          ],
        ],
      ),
    );
  }
}
