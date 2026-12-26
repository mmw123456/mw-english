import 'package:material_ui/material_ui.dart';

import '../../app/app_defaults.dart';
import '../../app/app_signals.dart';
import '../../app/shell/shell_padding.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../data/dao/settings_dao.dart';
import '../../data/study/study_mode.dart';
import 'deepseek_key_card.dart';

/// 设置页（v0.15.0：A+D 双色主题切换 + 学习模式 + 双队列配比 + 盲测停顿）。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _settings = SettingsDao();

  bool _loading = true;
  int _coreQuota = AppDefaults.defaultCoreQuota;
  int _favQuota = AppDefaults.defaultFavQuota;
  bool _include1B = false;
  bool _masked = false;
  bool _autoSpeak = true;
  ThemeMode _themeMode = AppSignals.themeMode.value;
  StudyMode _studyMode = StudyMode.recall;
  int _blindPause = 2;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final dual = await _settings.dualQuota();
      final include1B = await _settings.includeTier1B();
      final masked = await _settings.maskChinese();
      final autoSpeak = await _settings.autoSpeak();
      final theme = await _settings.themeMode();
      final studyMode = await _settings.studyMode();
      final pause = await _settings.blindPauseSeconds();
      if (!mounted) return;
      setState(() {
        _coreQuota = dual.core;
        _favQuota = dual.fav;
        _include1B = include1B;
        _masked = masked;
        _autoSpeak = autoSpeak;
        _themeMode = theme;
        _studyMode = studyMode;
        _blindPause = pause;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _saveDualQuota(int core, int fav) async {
    setState(() {
      _coreQuota = core;
      _favQuota = fav;
    });
    try {
      await _settings.setDualQuota(core: core, fav: fav);
      AppSignals.settingsUpdated();
    } catch (_) {}
  }

  Future<void> _saveInclude1B(bool value) async {
    setState(() => _include1B = value);
    try {
      await _settings.setIncludeTier1B(value);
      AppSignals.settingsUpdated();
    } catch (_) {
      if (mounted) setState(() => _include1B = !value);
    }
  }

  Future<void> _saveTheme(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    AppSignals.setThemeMode(mode);
    try {
      await _settings.setThemeMode(mode);
      AppSignals.settingsUpdated();
    } catch (_) {}
  }

  Future<void> _saveStudyMode(StudyMode mode) async {
    setState(() => _studyMode = mode);
    try {
      await _settings.setStudyMode(mode);
      AppSignals.settingsUpdated();
    } catch (_) {}
  }

  Future<void> _saveBlindPause(int sec) async {
    setState(() => _blindPause = sec);
    try {
      await _settings.setBlindPauseSeconds(sec);
      AppSignals.settingsUpdated();
    } catch (_) {}
  }

  Future<void> _saveMask(bool value) async {
    setState(() => _masked = value);
    try {
      await _settings.setMaskChinese(value);
      AppSignals.settingsUpdated();
    } catch (_) {
      if (mounted) setState(() => _masked = !value);
    }
  }

  Future<void> _saveAutoSpeak(bool value) async {
    setState(() => _autoSpeak = value);
    try {
      await _settings.setAutoSpeak(value);
      AppSignals.settingsUpdated();
    } catch (_) {
      if (mounted) setState(() => _autoSpeak = !value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: _loading
          ? const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : ListView(
              padding: ShellPadding.scroll(context),
              children: [
                const _GroupLabel('外观与模式'),
                _SettingsCard(
                  child: Column(
                    children: [
                      ThemeSwitchCard(
                        mode: _themeMode,
                        onChanged: _saveTheme,
                      ),
                      Divider(height: 1, color: p.divider),
                      _StudyModeRow(
                        mode: _studyMode,
                        onChanged: _saveStudyMode,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                const _GroupLabel('学习配比'),
                _DualQuotaCard(
                  coreQuota: _coreQuota,
                  favQuota: _favQuota,
                  onChanged: _saveDualQuota,
                ),
                const SizedBox(height: 10),
                _SettingsCard(
                  child: SettingSwitchRow(
                    key: const ValueKey('include-tier-1b'),
                    title: '纳入 Tier 1B 进阶词',
                    subtitle: '默认仅学 Tier 1A（913 词）',
                    value: _include1B,
                    onChanged: _saveInclude1B,
                  ),
                ),
                const SizedBox(height: 20),
                const _GroupLabel('显示'),
                _SettingsCard(
                  child: SettingSwitchRow(
                    key: const ValueKey('mask-chinese'),
                    title: '遮盖中文',
                    subtitle: '词库与详情页默认盖住中文释义',
                    value: _masked,
                    onChanged: _saveMask,
                  ),
                ),
                const SizedBox(height: 20),
                const _GroupLabel('朗读与盲测'),
                _SettingsCard(
                  child: Column(
                    children: [
                      SettingSwitchRow(
                        key: const ValueKey('auto-speak'),
                        title: '自动朗读',
                        subtitle: '每张新卡出现时读一遍单词',
                        value: _autoSpeak,
                        onChanged: _saveAutoSpeak,
                      ),
                      Divider(height: 1, color: p.divider),
                      _BlindPauseRow(
                        seconds: _blindPause,
                        onChanged: _saveBlindPause,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                const _GroupLabel('阅读'),
                const _SettingsCard(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: DeepSeekKeyCard(),
                  ),
                ),
              ],
            ),
    );
  }
}

/// 日间 A / 夜间 D 双色主题切换卡（公开供 widget 测试）。
class ThemeSwitchCard extends StatelessWidget {
  const ThemeSwitchCard({
    required this.mode,
    required this.onChanged,
    super.key,
  });

  final ThemeMode mode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final isDark = mode == ThemeMode.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('外观主题', style: text.bodyMedium),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _SegOption(
                  key: const ValueKey('theme-opt-light'),
                  label: '日间 A · 纸墨',
                  selected: !isDark,
                  palette: p,
                  onTap: () => onChanged(ThemeMode.light),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _SegOption(
                  key: const ValueKey('theme-opt-dark'),
                  label: '夜间 D · 暗墨',
                  selected: isDark,
                  palette: p,
                  onTap: () => onChanged(ThemeMode.dark),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StudyModeRow extends StatelessWidget {
  const _StudyModeRow({
    required this.mode,
    required this.onChanged,
  });

  final StudyMode mode;
  final ValueChanged<StudyMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('默认学习模式', style: text.bodyMedium),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _SegOption(
                  key: const ValueKey('mode-opt-recall'),
                  label: '主动回忆',
                  selected: mode == StudyMode.recall,
                  palette: p,
                  onTap: () => onChanged(StudyMode.recall),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _SegOption(
                  key: const ValueKey('mode-opt-choice'),
                  label: '四选一',
                  selected: mode == StudyMode.choice,
                  palette: p,
                  onTap: () => onChanged(StudyMode.choice),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SegOption extends StatelessWidget {
  const _SegOption({
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final AppPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? (palette.isDark ? palette.primaryBtnBg : palette.textPrimary)
        : palette.surfaceMuted;
    final fg = selected
        ? (palette.isDark ? palette.primaryBtnFg : palette.background)
        : palette.textSecondary;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        constraints: const BoxConstraints(minHeight: 42),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              ),
        ),
      ),
    );
  }
}

class _DualQuotaCard extends StatefulWidget {
  const _DualQuotaCard({
    required this.coreQuota,
    required this.favQuota,
    required this.onChanged,
  });

  final int coreQuota;
  final int favQuota;
  final void Function(int core, int fav) onChanged;

  @override
  State<_DualQuotaCard> createState() => _DualQuotaCardState();
}

class _DualQuotaCardState extends State<_DualQuotaCard> {
  late int _core = widget.coreQuota;
  late int _fav = widget.favQuota;

  @override
  void didUpdateWidget(covariant _DualQuotaCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _core = widget.coreQuota;
    _fav = widget.favQuota;
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.all(Radius.circular(AppTheme.cardRadius)),
        border: Border.fromBorderSide(BorderSide(color: p.divider, width: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('雅思核心（Tier 1A）', style: text.bodyMedium),
              const Spacer(),
              Text('$_core 词', style: AppTheme.numeric(text.titleSmall)),
            ],
          ),
          Slider(
            key: const ValueKey('core-quota-slider'),
            value: _core.toDouble(),
            min: 0,
            max: 40,
            divisions: 40,
            onChanged: (v) => setState(() => _core = v.round()),
            onChangeEnd: (v) => widget.onChanged(v.round(), _fav),
          ),
          Row(
            children: [
              Text('收藏本（优先 Tier 1A）', style: text.bodyMedium),
              const Spacer(),
              Text('$_fav 词', style: AppTheme.numeric(text.titleSmall)),
            ],
          ),
          Slider(
            key: const ValueKey('fav-quota-slider'),
            value: _fav.toDouble(),
            min: 0,
            max: 30,
            divisions: 30,
            onChanged: (v) => setState(() => _fav = v.round()),
            onChangeEnd: (v) => widget.onChanged(_core, v.round()),
          ),
          Text(
            '合计 ${_core + _fav} 词/天（默认 14 + 6 = 20）',
            style: text.labelSmall?.copyWith(color: p.textTertiary),
          ),
        ],
      ),
    );
  }
}

class _BlindPauseRow extends StatelessWidget {
  const _BlindPauseRow({
    required this.seconds,
    required this.onChanged,
  });

  final int seconds;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: Text('盲测停顿', style: text.bodyMedium),
          ),
          for (final s in const [1, 2, 3, 4, 5])
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: InkWell(
                onTap: () => onChanged(s),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: seconds == s
                        ? (p.isDark ? p.primaryBtnBg : p.textPrimary)
                        : p.surfaceMuted,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${s}s',
                    style: AppTheme.numeric(text.labelSmall).copyWith(
                      color: seconds == s
                          ? (p.isDark ? p.primaryBtnFg : p.background)
                          : p.textSecondary,
                      fontWeight: seconds == s ? FontWeight.w700 : FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 兼容旧测试引用的每日新词目标卡。
class DailyTargetCard extends StatefulWidget {
  const DailyTargetCard({
    required this.target,
    required this.onChanged,
    super.key,
  });

  final int target;
  final ValueChanged<int> onChanged;

  static const int minValue = AppDefaults.minDailyNewWords;
  static const int maxValue = AppDefaults.maxDailyNewWords;

  @override
  State<DailyTargetCard> createState() => _DailyTargetCardState();
}

class _DailyTargetCardState extends State<DailyTargetCard> {
  late int _value = SettingsDao.clampDailyTarget(widget.target);

  @override
  void didUpdateWidget(covariant DailyTargetCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target != widget.target) {
      _value = SettingsDao.clampDailyTarget(widget.target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.all(Radius.circular(AppTheme.cardRadius)),
        border: Border.fromBorderSide(BorderSide(color: p.divider, width: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('每日新词目标', style: text.bodyMedium),
              const Spacer(),
              Text('$_value 词', style: AppTheme.numeric(text.titleMedium)),
            ],
          ),
          const SizedBox(height: 4),
          Slider(
            key: const ValueKey('daily-target-slider'),
            value: _value.toDouble(),
            min: DailyTargetCard.minValue.toDouble(),
            max: DailyTargetCard.maxValue.toDouble(),
            divisions: DailyTargetCard.maxValue - DailyTargetCard.minValue,
            label: '$_value 词',
            onChanged: (v) => setState(() => _value = v.round()),
            onChangeEnd: (v) => widget.onChanged(v.round()),
          ),
        ],
      ),
    );
  }
}

class SettingSwitchRow extends StatelessWidget {
  const SettingSwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.bodyMedium),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: text.labelSmall?.copyWith(
                      color: p.textTertiary,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.all(Radius.circular(AppTheme.cardRadius)),
        border: Border.fromBorderSide(BorderSide(color: p.divider, width: 0.5)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: child,
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: p.textTertiary,
            ),
      ),
    );
  }
}
