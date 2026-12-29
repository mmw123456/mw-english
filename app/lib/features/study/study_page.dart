import 'package:material_ui/material_ui.dart';

import '../../app/app_defaults.dart';
import '../../app/app_signals.dart';
import '../../app/shell/shell_padding.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../app/theme/liquid_glass.dart';
import '../../app/widgets/motion_kit.dart';
import '../../app/widgets/press_scale.dart';
import '../../data/dao/settings_dao.dart';
import '../../data/dao/spelling_dao.dart';
import '../../data/dao/study_dao.dart';
import '../../data/dao/vocab_book_dao.dart';
import '../../data/dao/word_dao.dart';
import '../../data/study/study_mode.dart';
import '../lookup/lookup_page.dart';
import '../spelling/spelling_page.dart';
import 'blind_listen_page.dart';
import 'box_band.dart';
import 'study_heatmap.dart';
import 'study_session_page.dart';
import 'today_card.dart';

/// 学习页（v0.15.0：A+D 双色 + 主动回忆默认 + 听音盲测 + 双队列配比 + 35 分钟熔断）。
class StudyPage extends StatefulWidget {
  const StudyPage({super.key});

  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  static const _studyDao = StudyDao();
  static const _wordDao = WordDao();
  static const _bookDao = VocabBookDao();
  static const _settings = SettingsDao();
  static const _spelling = SqlSpellingStore();

  late final Listenable _signals = Listenable.merge([
    AppSignals.settingsChanged,
    AppSignals.libraryChanged,
  ]);

  TodayStats _stats = TodayStats.empty;
  int _poolTotal = 0;
  int _dayNumber = 0;
  Map<String, DayTotal> _dayTotals = const {};
  int _streak = 0;
  Map<int, int> _boxCounts = const {};
  int _spellCount = 0;
  StudyMode _defaultMode = StudyMode.recall;
  bool _loading = true;
  int _loadSeq = 0;
  String _loadedDayKey = StudyDao.dayKey(DateTime.now());

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _signals.addListener(_onDataChanged);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _signals.removeListener(_onDataChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (StudyDao.dayKey(DateTime.now()) != _loadedDayKey) {
        _load();
      }
    }
  }

  void _onDataChanged() => _load();

  Future<void> _load() async {
    final seq = ++_loadSeq;
    try {
      final now = DateTime.now();
      final todayKey = StudyDao.dayKey(now);
      final from = DateTime(now.year, now.month, now.day - 90);

      final results = await Future.wait([
        _studyDao.todayStats(),
        _wordDao.countMyWords(),
        _studyDao.studyDayNumber(),
        _studyDao.dailyTotals(from: from, to: now),
        _studyDao.studyStreak(),
        _studyDao.boxCounts(),
        _settings.addedCount(),
        _spelling.countToday(),
        _settings.studyMode(),
        _bookDao.tierStats(),
      ]);
      if (!mounted || seq != _loadSeq) return;
      _loadedDayKey = todayKey;
      final counts = results[5] as Map<int, int>;
      final bandSum = counts.values.fold<int>(0, (a, b) => a + b);
      final tierStats = results[9] as TierStats;
      final fallbackTotal = (results[1] as int) + (results[6] as int);
      setState(() {
        _stats = results[0] as TodayStats;
        _poolTotal = bandSum > 0
            ? bandSum
            : (tierStats.tier1A > 0 ? tierStats.tier1A : fallbackTotal);
        _dayNumber = results[2] as int;
        _dayTotals = results[3] as Map<String, DayTotal>;
        _streak = results[4] as int;
        _boxCounts = counts;
        _spellCount = results[7] as int;
        _defaultMode = results[8] as StudyMode;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _start({required bool onlyReview, StudyMode? mode}) async {
    final changed = await Navigator.of(context).push<bool>(
      SmoothPageRoute<bool>(
        builder: (_) => StudySessionPage(
          onlyReview: onlyReview,
          initialMode: mode ?? _defaultMode,
        ),
      ),
    );
    if (!mounted) return;
    if (changed != false) _load();
  }

  Future<void> _openBlindListen() async {
    await Navigator.of(context).push<void>(
      SmoothPageRoute<void>(builder: (_) => const BlindListenPage()),
    );
    if (!mounted) return;
    _load();
  }

  Future<void> _openLookup() async {
    await Navigator.of(context).push<void>(
      SmoothPageRoute<void>(builder: (_) => const LookupPage()),
    );
    if (!mounted) return;
    _load();
  }

  Future<void> _openSpelling() async {
    if (_spellCount <= 0) return;
    await Navigator.of(context).push<void>(
      SmoothPageRoute<void>(builder: (_) => const SpellingPage()),
    );
    if (!mounted) return;
    _load();
  }

  Future<void> _toggleTheme() async {
    final next = AppSignals.themeMode.value == ThemeMode.dark
        ? ThemeMode.light
        : ThemeMode.dark;
    AppSignals.setThemeMode(next);
    try {
      await _settings.setThemeMode(next);
      AppSignals.settingsUpdated();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = AppColors.of(context);
    final altMode =
        _defaultMode == StudyMode.recall ? StudyMode.choice : StudyMode.recall;

    return Scaffold(
      appBar: AppBar(
        title: const Text('学习'),
        actions: [
          IconButton(
            key: const ValueKey('home-theme-toggle'),
            tooltip: p.isDark ? '切到日间 A' : '切到夜间 D',
            onPressed: _toggleTheme,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              p.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              size: 19,
              color: p.textSecondary,
            ),
          ),
          IconButton(
            key: const ValueKey('home-lookup'),
            tooltip: '查词',
            onPressed: _openLookup,
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.search, size: 20, color: p.textSecondary),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 20),
            child: Center(
              child: Text(
                _loading
                    ? '　'
                    : (_dayNumber == 0 ? '未开始' : '第 $_dayNumber 天'),
                style: Theme.of(context)
                    .textTheme
                    .labelMedium
                    ?.copyWith(color: p.textTertiary),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          const Positioned(top: 0, left: 0, right: 0, child: LiquidTopWash()),
          RefreshIndicator(
            onRefresh: _load,
            color: p.ringOrange,
            backgroundColor: p.surface,
            child: ListView(
              padding: ShellPadding.scroll(context),
              children: [
                TodayCard(stats: _stats, loading: _loading),
                if (_stats.meltedDown) ...[
                  const SizedBox(height: 12),
                  _InfoNotice(
                    icon: Icons.self_improvement_outlined,
                    text: '今日累计学习已满 ${AppDefaults.sessionMeltdownMinutes} 分钟，'
                        '新词配额已归零，可仅做复习或明天继续。',
                  ),
                ] else if (_stats.softReminded) ...[
                  const SizedBox(height: 12),
                  _InfoNotice(
                    icon: Icons.schedule_outlined,
                    text: '今日已满 ${AppDefaults.sessionSoftRemindMinutes} 分钟，'
                        '可随时收尾留给真实输入与产出；满 ${AppDefaults.sessionMeltdownMinutes} 分钟新词暂停。',
                  ),
                ] else if (_stats.reduced) ...[
                  const SizedBox(height: 12),
                  _InfoNotice(
                    icon: Icons.schedule_rounded,
                    text: '断档 ${_stats.gapDays} 天，今天新词降到 ${_stats.newTarget} 个，'
                        '先把复习清掉。',
                  ),
                ],
                const SizedBox(height: 20),
                // 首页唯一主按钮：日间 12% 橙 tint 玻璃 + 墨字；夜间实色 #FF7847 + 深墨字 #0F1115。
                _PrimaryActionButton(
                  key: const ValueKey('start-study-btn'),
                  label: _stats.meltedDown ? '只复习' : '开始学习',
                  onTap: _loading
                      ? null
                      : () => _start(
                            onlyReview: _stats.meltedDown,
                            mode: _defaultMode,
                          ),
                ),
                const SizedBox(height: 10),
                ReviewLink(
                  label: _stats.dueReview == 0
                      ? '没有待复习'
                      : '只复习待复习 ${_stats.dueReview} 词',
                  onTap: _loading || _stats.dueReview == 0
                      ? null
                      : () => _start(onlyReview: true, mode: _defaultMode),
                ),
                const SizedBox(height: 2),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 4,
                  runSpacing: 0,
                  children: [
                    _SubModeLink(
                      key: const ValueKey('blind-listen-link'),
                      icon: Icons.hearing_outlined,
                      label: _stats.audioMissCount > 0
                          ? '听音盲测 · 漏词 ${_stats.audioMissCount}'
                          : '听音盲测',
                      onTap: _loading ? null : _openBlindListen,
                    ),
                    _SubModeLink(
                      key: const ValueKey('alt-mode-link'),
                      icon: Icons.quiz_outlined,
                      label: altMode == StudyMode.choice ? '四选一练习' : '主动回忆',
                      onTap: _loading
                          ? null
                          : () => _start(onlyReview: false, mode: altMode),
                    ),
                    SpellingLink(
                      count: _loading ? -1 : _spellCount,
                      onTap:
                          _loading || _spellCount <= 0 ? null : _openSpelling,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _StatsRow(
                  dayNumber: _dayNumber,
                  mastered: _stats.mastered,
                  total: _poolTotal,
                ),
                const SizedBox(height: 20),
                StudyHeatmap(totals: _dayTotals, streak: _streak),
                const SizedBox(height: 28),
                const _SectionLabel('怎么排的'),
                const SizedBox(height: 12),
                if (_boxCounts.isNotEmpty) ...[
                  BoxBand(counts: _boxCounts),
                  const SizedBox(height: 12),
                ],
                const _RuleNote(
                  '调度已升级为 FSRS-6（逾期超过 7 天自动阻尼重排）。七档色点对应记忆稳定度。',
                ),
                const SizedBox(height: 8),
                const _RuleNote(
                  '双队列默认雅思核心 Tier 1A（14 词）+ 收藏本 Tier 1A（6 词）；单日满 20 分钟温和提醒、满 35 分钟新词归零。',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoNotice extends StatelessWidget {
  const _InfoNotice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final style = Theme.of(context).textTheme.labelSmall;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: p.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: p.starred),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: style?.copyWith(color: p.textSecondary, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({
    required this.dayNumber,
    required this.mastered,
    required this.total,
  });

  final int dayNumber;
  final int mastered;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _StatBlock(
            label: '学习天数',
            value: dayNumber == 0 ? '0' : '$dayNumber',
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: _StatBlock(label: '已掌握', value: '$mastered')),
        const SizedBox(width: 12),
        Expanded(child: _StatBlock(label: '学习池', value: '$total')),
      ],
    );
  }
}

class _StatBlock extends StatelessWidget {
  const _StatBlock({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: p.divider, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: AppTheme.numeric(text.titleLarge)),
          const SizedBox(height: 4),
          Text(label, style: text.labelSmall?.copyWith(color: p.textTertiary)),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(text, style: Theme.of(context).textTheme.titleMedium);
  }
}

class _RuleNote extends StatelessWidget {
  const _RuleNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
            height: 1.65,
            color: p.textSecondary,
          ),
    );
  }
}

/// 首页唯一主按钮：日间 A 用 12% 橙 tint 玻璃 + 墨字；夜间 D 用实色 `#FF7847` + 深墨字 `#0F1115`。
class _PrimaryActionButton extends StatelessWidget {
  const _PrimaryActionButton({
    required this.label,
    required this.onTap,
    super.key,
  });

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final enabled = onTap != null;
    final text = Theme.of(context).textTheme;

    if (p.isDark) {
      return SizedBox(
        width: double.infinity,
        child: PressScale(
          enabled: enabled,
          child: FilledButton(
            onPressed: onTap,
            style: FilledButton.styleFrom(
              backgroundColor: p.primaryBtnBg,
              foregroundColor: p.primaryBtnFg,
              minimumSize: const Size.fromHeight(56),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            child: Text(
              label,
              style: text.labelLarge?.copyWith(
                fontSize: 18,
                color: enabled ? p.primaryBtnFg : p.textDisabled,
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: PressScale(
        enabled: enabled,
        child: GlassSurface(
          onTap: onTap,
          radius: 999,
          blur: 0,
          tintColor: p.ringOrange,
          tintAlpha: 0.12,
          minHeight: 56,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Center(
            child: Text(
              label,
              style: text.labelLarge?.copyWith(
                fontSize: 18,
                color: enabled ? p.primaryBtnFg : p.textDisabled,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubModeLink extends StatelessWidget {
  const _SubModeLink({
    required this.icon,
    required this.label,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final color = onTap != null ? p.textSecondary : p.textDisabled;

    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 17, color: color),
      label: Text(
        label,
        style: text.bodySmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
      style: TextButton.styleFrom(
        foregroundColor: p.textSecondary,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

class ReviewLink extends StatelessWidget {
  const ReviewLink({required this.label, required this.onTap, super.key});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final enabled = onTap != null;
    final text = Theme.of(context).textTheme;

    return Center(
      child: TextButton(
        key: const ValueKey('review-link'),
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: p.textSecondary,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        child: Text(
          label,
          style: text.bodyMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: enabled ? p.textSecondary : p.textDisabled,
          ),
        ),
      ),
    );
  }
}

class SpellingLink extends StatelessWidget {
  const SpellingLink({required this.count, required this.onTap, super.key});

  final int count;
  final VoidCallback? onTap;

  static String labelFor(int count) {
    if (count < 0) return '拼写练习';
    return count == 0 ? '今天没词可拼' : '拼写练习 · 今天 $count 词';
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final enabled = onTap != null;
    final color = enabled ? p.textSecondary : p.textDisabled;

    return TextButton.icon(
      key: const ValueKey('spelling-link'),
      onPressed: onTap,
      icon: Icon(Icons.spellcheck, size: 17, color: color),
      label: Text(
        labelFor(count),
        style: text.bodySmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
      style: TextButton.styleFrom(
        foregroundColor: p.textSecondary,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}
