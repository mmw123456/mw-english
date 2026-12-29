import 'package:material_ui/material_ui.dart';

import '../../app/app_defaults.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../app/widgets/rolling_int.dart';
import '../../data/dao/study_dao.dart';
import 'progress_ring.dart';

/// 首页任务卡（A+D 双色适配）。
class TodayCard extends StatelessWidget {
  const TodayCard({required this.stats, required this.loading, super.key});

  final TodayStats stats;
  final bool loading;

  static const double numberSize = 56;

  int get target => stats.meltedDown
      ? mathMax(stats.newLearned, 0)
      : (stats.newTarget <= 0
          ? AppDefaults.defaultCoreQuota + AppDefaults.defaultFavQuota
          : stats.newTarget);

  static int mathMax(int a, int b) => a > b ? a : b;

  double get ratio {
    if (stats.meltedDown) return 1.0;
    final goal = target <= 0 ? 1 : target;
    return (stats.newLearned / goal).clamp(0.0, 1.0);
  }

  String statusLine() {
    if (stats.meltedDown) {
      return '今日已满 ${AppDefaults.sessionMeltdownMinutes} 分钟 · 新词已暂停';
    }
    final done = stats.newLearned;
    final goal = target;
    if (done <= 0) return '今天还没开始 · 目标 $goal 词';
    if (done >= goal) return '今日目标完成';
    return '今日已学 $done / $goal，还差 ${goal - done} 词';
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final done = stats.newLearned;

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: p.divider, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '今日新词',
                style: text.labelMedium?.copyWith(color: p.textTertiary),
              ),
              Text(
                stats.meltedDown ? '已触发熔断' : '目标 $target 词',
                style: text.labelSmall?.copyWith(color: p.textTertiary),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Center(
            child: ProgressRing(
              value: loading ? 0 : ratio,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (loading)
                    Text('—', style: _numberStyle(text))
                  else
                    RollingInt(
                      key: const ValueKey('ring-count'),
                      value: done,
                      style: _numberStyle(text),
                    ),
                  Text(
                    stats.meltedDown ? '休息一下' : '/ $target',
                    style: AppTheme.numeric(text.labelMedium).copyWith(
                      color: p.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: Text(
              loading ? '　' : statusLine(),
              textAlign: TextAlign.center,
              style: text.titleSmall?.copyWith(
                fontWeight: FontWeight.w400,
                color: p.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(child: Center(child: _Metric(label: '新词', value: '$done'))),
              Expanded(child: Center(child: _Metric(label: '待复习', value: '${stats.dueReview}'))),
              Expanded(child: Center(child: _Metric(label: '答错', value: '${stats.wrongToday}'))),
            ],
          ),
        ],
      ),
    );
  }
}

TextStyle? _numberStyle(TextTheme text) =>
    text.displayLarge?.copyWith(fontSize: TodayCard.numberSize);

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: AppTheme.numeric(text.titleLarge?.copyWith(fontSize: 20)),
        ),
        const SizedBox(height: 2),
        Text(label, style: text.labelSmall?.copyWith(color: p.textTertiary)),
      ],
    );
  }
}
