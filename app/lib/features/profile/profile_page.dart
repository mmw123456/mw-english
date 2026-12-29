import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_defaults.dart';
import '../../app/app_signals.dart';
import '../../app/shell/shell_padding.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../app/theme/liquid_glass.dart';
import '../../data/backup/backup_service.dart';
import '../../data/dao/settings_dao.dart';
import '../stats/stats_page.dart';
import 'settings_page.dart';

/// 版本行文案（跟 pubspec 0.15.2+34 → arm64 2034 对齐）。
@visibleForTesting
String versionLabel(bool? shaderOn) {
  const base = '0.15.2 (2034)';
  if (shaderOn == null) return base;
  return '$base · ${shaderOn ? '真折射开' : '玻璃回落'}';
}

/// 我的（v0.15.0：激活本地 JSON / SQLite 快照备份与恢复，适配 A+D 双色主题）。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage>
    with AutomaticKeepAliveClientMixin {
  static const _settings = SettingsDao();
  static const _filesChannel = MethodChannel('com.mwenglish.app/files');

  bool? _shaderOn;
  int _coreQuota = AppDefaults.defaultCoreQuota;
  int _favQuota = AppDefaults.defaultFavQuota;
  bool _busy = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    AppSignals.settingsChanged.addListener(_loadTarget);
    _probeShader();
    _loadTarget();
  }

  @override
  void dispose() {
    AppSignals.settingsChanged.removeListener(_loadTarget);
    super.dispose();
  }

  Future<void> _loadTarget() async {
    try {
      final dual = await _settings.dualQuota();
      if (!mounted) return;
      setState(() {
        _coreQuota = dual.core;
        _favQuota = dual.fav;
      });
    } catch (_) {}
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
    );
    if (!mounted) return;
    _loadTarget();
  }

  Future<void> _openStats() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const StatsPage()),
    );
  }

  Future<void> _probeShader() async {
    var on = false;
    if (GlassRefraction.supported) {
      on = await GlassRefraction.ensureLoaded() != null;
    }
    if (!mounted) return;
    setState(() => _shaderOn = on);
  }

  Future<void> _exportBackup() async {
    if (_busy) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('导出本地快照'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('json'),
            child: const Text('JSON 快照（推荐，不含 Key）'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('sqlite'),
            child: const Text('SQLite 整库快照（.sqlite）'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final ts = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      final isJson = choice == 'json';
      final name = isJson ? 'mw-english-$ts.json' : 'mw-english-$ts.sqlite';
      final bytes = isJson
          ? await BackupService.exportJsonBytes()
          : await BackupService.exportSqliteBytes();
      final mime = isJson ? 'application/json' : 'application/octet-stream';
      final saved = await _filesChannel.invokeMethod<bool>(
        'saveDocument',
        <String, Object?>{
          'bytes': bytes,
          'fileName': name,
          'mimeType': mime,
        },
      );
      if (!mounted) return;
      if (saved == true) {
        _toast('已导出快照（不含 API Key）');
      }
    } catch (e) {
      if (mounted) _toast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importBackup() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入并恢复快照？'),
        content: const Text('恢复前会自动保留一份本地回滚副本；DeepSeek API Key 不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('选择文件'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      const group = XTypeGroup(
        label: 'MW English 快照',
        extensions: <String>['json', 'sqlite', 'db'],
      );
      final file = await openFile(acceptedTypeGroups: const [group]);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final lower = file.name.toLowerCase();
      if (lower.endsWith('.json')) {
        final count = await BackupService.restoreFromJsonBytes(bytes);
        final mode = await _settings.themeMode();
        AppSignals.setThemeMode(mode);
        AppSignals.settingsUpdated();
        AppSignals.libraryUpdated();
        if (mounted) _toast('已恢复 JSON 快照（$count 条记录）');
      } else {
        await BackupService.restoreFromSqliteBytes(bytes);
        final mode = await _settings.themeMode();
        AppSignals.setThemeMode(mode);
        AppSignals.settingsUpdated();
        AppSignals.libraryUpdated();
        if (mounted) _toast('已恢复 SQLite 快照');
      }
    } catch (e) {
      if (mounted) _toast('恢复失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('我的')),
      body: ListView(
        padding: ShellPadding.scroll(context),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: p.divider, width: 0.5),
            ),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.surfaceMuted,
                    shape: BoxShape.circle,
                  ),
                  child: Text('MW', style: text.labelLarge),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('本地账号', style: text.titleSmall),
                      const SizedBox(height: 3),
                      Text(
                        '无登录 · 数据只存本机',
                        style: text.labelSmall?.copyWith(color: p.textTertiary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const _GroupLabel('学习'),
          _Tile(
            key: const ValueKey('profile-theme-toggle'),
            icon: p.isDark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
            title: '外观主题',
            value: p.isDark ? '夜间 D · 暗墨' : '日间 A · 纸墨',
            onTap: _toggleTheme,
          ),
          _Tile(
            icon: Icons.tune,
            title: '设置',
            value: '核心 $_coreQuota + 收藏 $_favQuota',
            onTap: _openSettings,
          ),
          _Tile(
            icon: Icons.insights_outlined,
            title: '学习统计',
            value: '查看',
            onTap: _openStats,
          ),
          const _Tile(icon: Icons.timeline, title: '复习节奏', value: 'FSRS-6'),
          const SizedBox(height: 20),
          const _GroupLabel('数据'),
          _Tile(
            key: const ValueKey('backup-export'),
            icon: Icons.file_download_outlined,
            title: '导出进度',
            value: _busy ? '处理中…' : 'JSON / SQLite',
            onTap: _exportBackup,
          ),
          _Tile(
            key: const ValueKey('backup-import'),
            icon: Icons.file_upload_outlined,
            title: '导入进度',
            value: _busy ? '处理中…' : '恢复快照',
            onTap: _importBackup,
          ),
          const SizedBox(height: 20),
          const _GroupLabel('关于'),
          _Tile(
            icon: Icons.article_outlined,
            title: '版本',
            value: versionLabel(_shaderOn),
          ),
          const _Tile(icon: Icons.cloud_off_outlined, title: '网络', value: '离线优先'),
          const SizedBox(height: 32),
          Center(
            child: Text(
              'MW English',
              style: text.labelSmall?.copyWith(
                color: p.textTertiary,
                letterSpacing: 2,
              ),
            ),
          ),
        ],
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

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.title,
    required this.value,
    this.onTap,
    super.key,
  });

  final IconData icon;
  final String title;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: p.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: p.divider, width: 0.5),
            ),
            child: Row(
              children: [
                Icon(icon, size: 18, color: p.textSecondary),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: text.bodyMedium)),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: text.labelSmall?.copyWith(color: p.textTertiary),
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded,
                      size: 16, color: p.textTertiary),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
