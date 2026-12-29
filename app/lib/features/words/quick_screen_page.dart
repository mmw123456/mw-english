import 'package:material_ui/material_ui.dart';

import '../../app/app_signals.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../app/widgets/motion_kit.dart';
import '../../data/dao/vocab_book_dao.dart';

/// 熟词快筛批量标已掌握 / 斩词（v0.15.0）。
///
/// 轻点左侧「掌握」或右侧「斩」，一次勾选一批后底部一键写入（单事务）。
class QuickScreenPage extends StatefulWidget {
  const QuickScreenPage({
    this.debugItems,
    this.onCommit,
    super.key,
  });

  @visibleForTesting
  final List<ScreenWordItem>? debugItems;

  @visibleForTesting
  final Future<({int mastered, int killed})> Function(
    Set<String> mastered,
    Set<String> killed,
  )? onCommit;

  @override
  State<QuickScreenPage> createState() => _QuickScreenPageState();
}

class _QuickScreenPageState extends State<QuickScreenPage> {
  static const _dao = VocabBookDao();

  String _tier = '1A';
  List<ScreenWordItem> _items = const [];
  final Set<String> _mastered = <String>{};
  final Set<String> _killed = <String>{};
  final Set<String> _revealed = <String>{};
  bool _loading = true;
  bool _saving = false;
  String? _error;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = widget.debugItems ??
          await _dao.loadScreenCandidates(tier: _tier, limit: 120);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _items = list;
        _mastered.clear();
        _killed.clear();
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = '待筛词表读取失败，请重试。';
        _loading = false;
      });
    }
  }

  void _toggleMastered(String key) {
    if (_saving) return;
    setState(() {
      _killed.remove(key);
      if (!_mastered.remove(key)) _mastered.add(key);
    });
  }

  void _toggleKilled(String key) {
    if (_saving) return;
    setState(() {
      _mastered.remove(key);
      if (!_killed.remove(key)) _killed.add(key);
    });
  }

  void _markAllVisibleMastered() {
    if (_saving) return;
    setState(() {
      for (final item in _items.take(30)) {
        _killed.remove(item.wordKey);
        _mastered.add(item.wordKey);
      }
    });
  }

  Future<void> _commit() async {
    if (_saving || (_mastered.isEmpty && _killed.isEmpty)) return;
    final masteredSnapshot = Set<String>.of(_mastered);
    final killedSnapshot = Set<String>.of(_killed);
    setState(() => _saving = true);
    try {
      final res = widget.onCommit != null
          ? await widget.onCommit!(masteredSnapshot, killedSnapshot)
          : await _dao.batchScreen(
              masteredKeys: masteredSnapshot,
              killedKeys: killedSnapshot,
            );
      AppSignals.libraryUpdated();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已标掌握 ${res.mastered} 词 · 已斩 ${res.killed} 词'),
        ),
      );
      if (widget.debugItems != null) {
        setState(() {
          _items = _items
              .where((e) =>
                  !masteredSnapshot.contains(e.wordKey) &&
                  !killedSnapshot.contains(e.wordKey))
              .toList();
          _mastered.clear();
          _killed.clear();
          _saving = false;
        });
      } else {
        setState(() => _saving = false);
        await _load();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('批量保存失败，稍后再试')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final totalSelected = _mastered.length + _killed.length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('熟词快筛'),
        actions: [
          if (_items.isNotEmpty)
            TextButton(
              key: const ValueKey('screen-select-30'),
              onPressed: _saving ? null : _markAllVisibleMastered,
              child: const Text('前30全掌握'),
            ),
        ],
      ),
      body: Column(
        children: [
          if (widget.debugItems == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
              child: SlidingSegmented<String>(
                items: const [
                  (value: '1A', label: 'Tier 1A', key: null),
                  (value: '1B', label: 'Tier 1B', key: null),
                  (value: '3', label: 'Tier 3', key: null),
                ],
                selected: _tier,
                onChanged: (t) {
                  if (_saving || _tier == t) return;
                  setState(() => _tier = t);
                  _load();
                },
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : _error != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _error!,
                              style: text.bodyMedium?.copyWith(color: p.textSecondary),
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: _load,
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      )
                    : _items.isEmpty
                    ? Center(
                        child: Text(
                          '当前分层已无待筛词条',
                          style: text.bodyMedium?.copyWith(color: p.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                        itemCount: _items.length,
                        itemBuilder: (context, i) {
                          final item = _items[i];
                          final isM = _mastered.contains(item.wordKey);
                          final isK = _killed.contains(item.wordKey);
                          final rev = _revealed.contains(item.wordKey);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                            decoration: BoxDecoration(
                              color: isM
                                  ? p.rateEasyBg
                                  : (isK ? p.rateAgainBg : p.surface),
                              borderRadius:
                                  BorderRadius.circular(AppTheme.cardRadius),
                              border: Border.all(
                                color: isM
                                    ? p.rateEasyBorder
                                    : (isK ? p.rateAgainBorder : p.divider),
                                width: isM || isK ? 1 : 0.5,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: InkWell(
                                    onTap: () => setState(() {
                                      if (!_revealed.remove(item.wordKey)) {
                                        _revealed.add(item.wordKey);
                                      }
                                    }),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(item.wordKey, style: text.titleSmall),
                                        const SizedBox(height: 2),
                                        Text(
                                          rev
                                              ? item.meaning.replaceAll('\n', ' ')
                                              : '轻点查看释义',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: text.labelSmall?.copyWith(
                                            color: rev
                                                ? p.textSecondary
                                                : p.textTertiary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                TextButton(
                                  key: ValueKey('screen-master-${item.wordKey}'),
                                  onPressed: () => _toggleMastered(item.wordKey),
                                  style: TextButton.styleFrom(
                                    foregroundColor: p.textPrimary,
                                    minimumSize: const Size(48, 40),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                  ),
                                  child: Text(
                                    isM ? '已选掌握' : '掌握',
                                    style: text.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  key: ValueKey('screen-kill-${item.wordKey}'),
                                  onPressed: () => _toggleKilled(item.wordKey),
                                  style: TextButton.styleFrom(
                                    foregroundColor: p.textSecondary,
                                    minimumSize: const Size(44, 40),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                  ),
                                  child: Text(
                                    isK ? '已选斩' : '斩',
                                    style: text.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: isK ? p.confFg : p.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: FilledButton(
          key: const ValueKey('screen-commit'),
          onPressed: (_saving || totalSelected == 0) ? null : _commit,
          child: Text(
            _saving
                ? '保存中…'
                : (totalSelected == 0
                    ? '先勾选掌握或斩词'
                    : '批量提交：掌握 ${_mastered.length} · 斩 ${_killed.length}'),
          ),
        ),
      ),
    );
  }
}
