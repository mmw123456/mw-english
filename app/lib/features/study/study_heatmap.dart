import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../data/dao/study_dao.dart';

/// 学习热力图（保留安静蓝阶，绝无断签惩罚或红字倒计时，适配日间 A / 夜间 D）。
class StudyHeatmap extends StatefulWidget {
  const StudyHeatmap({
    required this.totals,
    required this.streak,
    this.now,
    super.key,
  });

  final Map<String, DayTotal> totals;
  final int streak;

  @visibleForTesting
  final DateTime? now;

  static const int weeks = 12;
  static const int daysPerWeek = 7;
  static const double gap = 4;
  static const Color todayBorder = AppColors.heatmapTodayBorder;

  /// 日间默认色阶（保留给纯函数测试直接断言）。
  @visibleForTesting
  static Color colorFor(int total, {AppPalette? palette}) {
    final empty = palette?.heatmapEmpty ?? AppColors.heatmapEmpty;
    final blue = palette?.accentBlue ?? AppColors.accentBlue;
    if (total <= 0) return empty;
    if (total < 10) return blue.withValues(alpha: 0.25);
    if (total < 20) return blue.withValues(alpha: 0.50);
    if (total < 30) return blue.withValues(alpha: 0.75);
    return blue;
  }

  @override
  State<StudyHeatmap> createState() => _StudyHeatmapState();
}

class _StudyHeatmapState extends State<StudyHeatmap> {
  DateTime? _selected;

  static DateTime _shift(DateTime d, int days) =>
      DateTime(d.year, d.month, d.day + days);

  DateTime get _today {
    final n = widget.now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  DateTime get _start {
    final t = _today;
    final monday = _shift(t, -(t.weekday - 1));
    return _shift(monday, -(StudyHeatmap.weeks - 1) * 7);
  }

  DateTime _dateAt(int col, int row) => _shift(_start, col * 7 + row);

  DayTotal _totalOf(DateTime d) =>
      widget.totals[StudyDao.dayKey(d)] ?? DayTotal.empty;

  bool get _hasAnyRecord {
    for (var i = 0; i < StudyHeatmap.weeks * StudyHeatmap.daysPerWeek; i++) {
      if (_totalOf(_shift(_start, i)).total > 0) return true;
    }
    return false;
  }

  String? _monthLabel(int col) {
    if (col == 0) return '${_shift(_start, 0).month}月';
    final prev = _shift(_start, (col - 1) * 7).month;
    final cur = _shift(_start, col * 7).month;
    return prev == cur ? null : '$cur月';
  }

  String get _caption {
    final d = _selected ?? _today;
    final total = _totalOf(d).total;
    final label = '${d.month}月${d.day}日';
    return total == 0 ? '$label · 没学' : '$label · 学了 $total 词';
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(20),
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
              Text('学习足迹', style: text.titleMedium),
              Text(
                widget.streak == 0 ? '还没开始' : '连续 ${widget.streak} 天',
                style: text.labelSmall?.copyWith(color: p.textTertiary),
              ),
            ],
          ),
          if (!_hasAnyRecord) ...[
            const SizedBox(height: 6),
            Text(
              '从今天开始记',
              key: const ValueKey('heatmap-empty-hint'),
              style: text.labelSmall?.copyWith(color: p.textTertiary),
            ),
          ],
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final raw = (constraints.maxWidth -
                      StudyHeatmap.gap * (StudyHeatmap.weeks - 1)) /
                  StudyHeatmap.weeks;
              final cell = math.min(
                30.0,
                math.max(4.0, (raw * 10).floorToDouble() / 10),
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _MonthRuler(cell: cell, labelAt: _monthLabel),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      for (var col = 0; col < StudyHeatmap.weeks; col++) ...[
                        if (col > 0) const SizedBox(width: StudyHeatmap.gap),
                        Column(
                          children: [
                            for (var row = 0;
                                row < StudyHeatmap.daysPerWeek;
                                row++)
                              Padding(
                                padding: EdgeInsets.only(
                                  top: row == 0 ? 0 : StudyHeatmap.gap,
                                ),
                                child: _cell(context, _dateAt(col, row), cell, p),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Text(
            _caption,
            key: const ValueKey('heatmap-caption'),
            style: text.labelSmall?.copyWith(color: p.textTertiary),
          ),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, DateTime date, double cell, AppPalette p) {
    if (date.isAfter(_today)) return const SizedBox.shrink();

    final total = _totalOf(date).total;
    final key = StudyDao.dayKey(date);
    final selected = StudyDao.dayKey(_selected ?? _today) == key;
    final isToday = key == StudyDao.dayKey(_today);
    final radius = BorderRadius.circular(3);

    final Color? ringColor = isToday
        ? p.heatmapTodayBorder
        : (selected ? p.textPrimary : null);
    final double ringWidth = isToday ? 1.5 : 1.0;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _selected = date),
      child: Semantics(
        label: '${date.month}月${date.day}日，$total 词',
        child: Container(
          key: ValueKey('heat-cell-$key'),
          width: cell,
          height: cell,
          decoration: BoxDecoration(
            color: StudyHeatmap.colorFor(total, palette: p),
            borderRadius: radius,
            border: total == 0
                ? Border.all(color: p.divider, width: 0.5)
                : null,
          ),
          foregroundDecoration: ringColor == null
              ? null
              : BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: ringColor, width: ringWidth),
                ),
        ),
      ),
    );
  }
}

class _MonthRuler extends StatelessWidget {
  const _MonthRuler({required this.cell, required this.labelAt});

  final double cell;
  final String? Function(int col) labelAt;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return SizedBox(
      height: 14,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var col = 0; col < StudyHeatmap.weeks; col++)
            if (labelAt(col) != null)
              Positioned(
                left: col * (cell + StudyHeatmap.gap),
                top: 0,
                child: Text(
                  labelAt(col)!,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontSize: 12,
                        height: 1.1,
                        color: p.textTertiary,
                      ),
                ),
              ),
        ],
      ),
    );
  }
}
