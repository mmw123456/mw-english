import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_signals.dart';
import '../../app/shell/shell_padding.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../app/widgets/box_badge.dart';
import '../../app/widgets/motion_kit.dart';
import '../../app/widgets/search_capsule.dart';
import '../../data/dao/detail_dao.dart';
import '../../data/dao/settings_dao.dart';
import '../../data/dao/study_dao.dart';
import '../../data/dao/vocab_book_dao.dart';
import '../../data/dao/word_dao.dart';
import '../../data/db/app_database.dart';
import '../../data/lookup/lookup_service.dart';
import '../../data/models/killed_word.dart';
import '../../data/models/word_entry.dart';
import '../../data/vocab/ielts_tier_bank.dart';
import 'import_page.dart';
import 'quick_screen_page.dart';
import 'word_detail_page.dart';

/// 词库页（v0.15.0：多词本/分层筛选 + 听觉漏词 + 熟词快筛 + A+D 双色适配）。
class WordsPage extends StatefulWidget {
  const WordsPage({super.key});

  @override
  State<WordsPage> createState() => _WordsPageState();
}

class _WordsPageState extends State<WordsPage>
    with AutomaticKeepAliveClientMixin {
  static const _dao = WordDao();
  static const _bookDao = VocabBookDao();
  static const _settings = SettingsDao();
  static const _detailDao = DetailDao();
  static final _lookup = LookupService();
  static const _studyDao = StudyDao();

  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;

  bool _loading = true;
  String? _error;

  late final Listenable _signals = Listenable.merge([
    AppSignals.settingsChanged,
    AppSignals.libraryChanged,
  ]);

  int _myCount = 0;
  int _addedCount = 0;
  int _dictCount = 0;
  TierStats _tierStats = const TierStats();
  List<WordEntry> _myWords = const [];
  List<DictEntry> _addedWords = const [];
  List<TierWordRowData> _filteredRows = const [];
  Map<String, int> _boxOf = const {};
  List<KilledWord> _killed = const [];
  bool _showKilled = false;

  /// `'all'` / `'1A'` / `'1B'` / `'2'` / `'3'` / `'audio_miss'`
  String _filter = 'all';

  _OrderMode _order = _OrderMode.original;
  List<WordEntry> _shuffled = const [];
  List<WordEntry> _byAddedAt = const [];

  bool _masked = false;
  final Set<String> _revealed = <String>{};

  bool _searching = false;
  String _query = '';
  List<WordEntry> _hitMy = const [];
  List<DictEntry> _hitAdded = const [];
  List<DictEntry> _hitDict = const [];

  @override
  void initState() {
    super.initState();
    _signals.addListener(_onDataChanged);
    _loadBase();
  }

  @override
  void dispose() {
    _signals.removeListener(_onDataChanged);
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onDataChanged() {
    if (!mounted) return;
    _loadBase();
    if (_searching && _query.isNotEmpty) _runSearch(_query);
  }

  @override
  bool get wantKeepAlive => true;

  int _loadSeq = 0;
  int _filterSeq = 0;
  int _searchSeq = 0;

  Future<void> _loadBase() async {
    final seq = ++_loadSeq;
    try {
      final counts = await Future.wait([
        _dao.countMyWords(),
        _dao.countDictionary(),
        _settings.addedCount(),
      ]);
      final words = await _dao.loadMyWords(limit: 1000);
      final added = await _dao.loadAddedWords();
      final masked = await _settings.maskChinese();
      var boxOf = const <String, int>{};
      try {
        boxOf = await _studyDao.boxByWord();
      } catch (_) {}
      var killed = const <KilledWord>[];
      try {
        killed = await _studyDao.killedWords();
      } catch (_) {}
      var tierStats = const TierStats();
      try {
        tierStats = await _bookDao.tierStats();
      } catch (_) {}
      var filtered = const <TierWordRowData>[];
      if (_filter != 'all') {
        try {
          filtered = await _bookDao.loadByFilter(_filter);
        } catch (_) {}
      }
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _myCount = counts[0];
        _dictCount = counts[1];
        _addedCount = counts[2];
        _tierStats = tierStats;
        _myWords = words;
        _addedWords = added;
        _filteredRows = filtered;
        _byAddedAt = words.reversed.toList();
        _boxOf = boxOf;
        _killed = killed;
        _masked = masked;
        _loading = false;
        if (_order == _OrderMode.random) _shuffled = _shuffle(words);
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = e is DatabaseUnavailable ? '词库打不开' : '词库读取失败';
        _loading = false;
      });
    }
  }

  Future<void> _selectFilter(String f) async {
    if (_filter == f) return;
    final seq = ++_filterSeq;
    setState(() => _filter = f);
    if (f == 'all') {
      setState(() => _filteredRows = const []);
      return;
    }
    try {
      final rows = await _bookDao.loadByFilter(f);
      if (!mounted || seq != _filterSeq) return;
      setState(() => _filteredRows = rows);
    } catch (_) {
      if (!mounted || seq != _filterSeq) return;
      setState(() => _filteredRows = const []);
    }
  }

  List<WordEntry> _shuffle(List<WordEntry> src) {
    final list = List<WordEntry>.of(src);
    list.shuffle();
    return list;
  }

  void _cycleOrder() {
    setState(() {
      _order = switch (_order) {
        _OrderMode.original => _OrderMode.random,
        _OrderMode.random => _OrderMode.addedAt,
        _OrderMode.addedAt => _OrderMode.original,
      };
      if (_order == _OrderMode.random) _shuffled = _shuffle(_myWords);
    });
  }

  Future<void> _toggleMask() async {
    final next = !_masked;
    try {
      await _settings.setMaskChinese(next);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('切换遮盖失败，稍后再试')),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _masked = next;
      _revealed.clear();
    });
  }

  void _toggleReveal(String key) => setState(() {
        if (!_revealed.remove(key)) _revealed.add(key);
      });

  void _onQueryChanged(String raw) {
    _debounce?.cancel();
    _searchSeq++;
    final q = raw.trim();
    if (q.isEmpty) {
      setState(() {
        _searching = false;
        _query = '';
        _hitMy = const [];
        _hitAdded = const [];
        _hitDict = const [];
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 260), () => _runSearch(q));
  }

  Future<void> _runSearch(String q) async {
    final seq = ++_searchSeq;
    try {
      final hits = await _lookup.search(q);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _query = q;
        _searching = true;
        _hitMy = hits.book;
        _hitDict = hits.dict;
        _hitAdded = hits.added;
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _query = q;
        _searching = true;
        _hitMy = const [];
        _hitAdded = const [];
        _hitDict = const [];
      });
    }
  }

  Future<void> _openImport() async {
    final imported = await Navigator.of(context).push<int>(
      SmoothPageRoute<int>(builder: (_) => const ImportPage()),
    );
    if (!mounted || imported == null) return;
    _loadBase();
    if (_searching && _query.isNotEmpty) _runSearch(_query);
    if (imported > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导入 $imported 个词，按添加顺序排进收藏本')),
      );
    }
  }

  Future<void> _openQuickScreen() async {
    await Navigator.of(context).push<void>(
      SmoothPageRoute<void>(builder: (_) => const QuickScreenPage()),
    );
    if (!mounted) return;
    _loadBase();
  }

  Future<void> _openDetail(String wordKey, {String? displayWord}) async {
    await Navigator.of(context).push(
      SmoothPageRoute<void>(
        builder: (_) => WordDetailPage(wordKey: wordKey, displayWord: displayWord),
      ),
    );
    if (!mounted) return;
    _loadBase();
    if (_searching && _query.isNotEmpty) _runSearch(_query);
  }

  Future<void> _removeAdded(String wordKey, String word) async {
    try {
      await _detailDao.removeFromMyList(wordKey);
      AppSignals.libraryUpdated();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('移除失败，稍后再试')),
        );
      }
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已移除 $word'), duration: const Duration(seconds: 2)),
    );
    _loadBase();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = AppColors.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('词库'),
        actions: [
          IconButton(
            key: const ValueKey('quick-screen-entry'),
            tooltip: '熟词快筛',
            onPressed: _openQuickScreen,
            icon: Icon(Icons.bolt_rounded, size: 20, color: p.textSecondary),
          ),
          IconButton(
            key: const ValueKey('import-entry'),
            tooltip: '导入词表',
            onPressed: _openImport,
            icon: Icon(Icons.file_upload_outlined,
                size: 20, color: p.textSecondary),
          ),
          IconButton(
            tooltip: _masked ? '取消遮盖中文' : '遮盖中文',
            onPressed: _toggleMask,
            icon: Icon(
              _masked ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              size: 20,
              color: _masked ? p.textPrimary : p.textSecondary,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
            child: SearchCapsule(
              key: const ValueKey('words-search'),
              controller: _searchCtrl,
              onChanged: _onQueryChanged,
              onClear: () {
                _searchCtrl.clear();
                _onQueryChanged('');
              },
            ),
          ),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error != null) {
      return _EmptyState(
        icon: Icons.storage_outlined,
        title: _error!,
        note: '词库随安装包提供，重装 App 可恢复',
      );
    }
    return _searching ? _searchResult() : _browse();
  }

  Future<void> _restoreKilled(KilledWord k) async {
    try {
      await _studyDao.restore(k.wordKey);
      AppSignals.libraryUpdated();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('恢复没写进库，稍后再试')),
      );
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已恢复 ${k.word}'), duration: const Duration(seconds: 2)),
    );
    _loadBase();
  }

  Widget _browse() {
    if (_filter != 'all') {
      return ListView.builder(
        padding: ShellPadding.scroll(context),
        itemCount: _filteredRows.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) return _header();
          final row = _filteredRows[i - 1];
          return _TierWordRow(
            data: row,
            masked: _masked,
            revealed: _revealed.contains('t-${row.wordKey}'),
            onToggleMask: () => _toggleReveal('t-${row.wordKey}'),
            onTap: () => _openDetail(row.wordKey, displayWord: row.wordKey),
          );
        },
      );
    }

    final myWords = switch (_order) {
      _OrderMode.original => _myWords,
      _OrderMode.random => _shuffled,
      _OrderMode.addedAt => _byAddedAt,
    };

    final addedFirst = _order == _OrderMode.addedAt;
    final myOffset = addedFirst ? _addedWords.length : 0;
    final addedOffset = addedFirst ? 0 : myWords.length;

    final hasKilled = _killed.isNotEmpty;
    final killedRows = hasKilled && _showKilled ? _killed.length : 0;
    final headCount = 1 + (hasKilled ? 1 : 0) + killedRows;

    return ListView.builder(
      padding: ShellPadding.scroll(context),
      itemCount: headCount + myWords.length + _addedWords.length,
      itemBuilder: (context, i) {
        if (i == 0) return _header();
        if (hasKilled && i == 1) return _killedHeader();
        if (hasKilled && _showKilled && i >= 2 && i < 2 + _killed.length) {
          final k = _killed[i - 2];
          return KilledRow(
            entry: k,
            masked: _masked,
            revealed: _revealed.contains('k-${k.wordKey}'),
            onToggleMask: () => _toggleReveal('k-${k.wordKey}'),
            onRestore: () => _restoreKilled(k),
          );
        }

        final j = i - headCount;
        final mi = j - myOffset;
        if (mi >= 0 && mi < myWords.length) {
          final entry = myWords[mi];
          return WordRow(
            entry: entry,
            box: _boxOf[entry.wordKey] ?? 0,
            masked: _masked,
            revealed: _revealed.contains('w-${entry.wordKey}'),
            onToggleMask: () => _toggleReveal('w-${entry.wordKey}'),
            onTap: () => _openDetail(entry.wordKey, displayWord: entry.word),
          );
        }

        final added = _addedWords[j - addedOffset];
        return AddedRow(
          entry: added,
          box: _boxOf[added.word] ?? 0,
          masked: _masked,
          revealed: _revealed.contains('w-${added.word}'),
          onToggleMask: () => _toggleReveal('w-${added.word}'),
          onTap: () => _openDetail(added.word, displayWord: added.word),
          onRemove: () => _removeAdded(added.word, added.word),
        );
      },
    );
  }

  Widget _filterBar() {
    final p = AppColors.of(context);
    final items = <(String, String)>[
      ('all', '全部'),
      ('1A', 'Tier 1A · ${_tierStats.tier1A}'),
      ('1B', '1B · ${_tierStats.tier1B}'),
      ('2', '挂靠 · ${_tierStats.tier2}'),
      ('3', '冷存档 · ${_tierStats.tier3}'),
      ('audio_miss', '听觉漏词 · ${_tierStats.audioMiss}'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (key, label) in items) ...[
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                key: ValueKey('tier-filter-$key'),
                label: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: _filter == key ? FontWeight.w700 : FontWeight.w400,
                    color: _filter == key
                        ? (p.isDark ? p.primaryBtnFg : p.background)
                        : p.textSecondary,
                  ),
                ),
                selected: _filter == key,
                selectedColor: p.isDark ? p.ringOrange : p.textPrimary,
                backgroundColor: p.surfaceMuted,
                side: BorderSide(color: p.divider, width: 0.5),
                showCheckmark: false,
                onSelected: (_) => _selectFilter(key),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _killedHeader() {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        key: const ValueKey('killed-group'),
        onTap: () => setState(() => _showKilled = !_showKilled),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: p.surfaceMuted,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(Icons.block_rounded, size: 15, color: p.textTertiary),
              const SizedBox(width: 8),
              Text(
                '已斩',
                style: text.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: p.textTertiary,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${_killed.length} 词',
                style: text.labelSmall?.copyWith(color: p.textTertiary),
              ),
              const Spacer(),
              Text(
                _showKilled ? '收起' : '查看',
                style: text.labelSmall?.copyWith(color: p.textTertiary),
              ),
              Icon(
                _showKilled ? Icons.expand_less : Icons.expand_more,
                size: 16,
                color: p.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _LibCard(
                label: '雅思核心',
                value: _tierStats.total > 0 ? '${_tierStats.total}' : '$_myCount',
                unit: '词',
                note: _tierStats.total > 0
                    ? '1A ${_tierStats.tier1A} · 收藏 $_addedCount'
                    : '单词本原序',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _LibCard(
                label: '离线词典',
                value: _dictCount.toString().replaceAllMapped(
                      RegExp(r'(\d)(?=(\d{3})+$)'),
                      (m) => '${m[1]},',
                    ),
                unit: '词',
                note: 'ECDICT 裁剪档',
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _filterBar(),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              _filter == 'all'
                  ? '词表'
                  : (_filter == 'audio_miss'
                      ? '听觉漏词 · ${_filteredRows.length}'
                      : '${IeltsTierBank.tierLabel(_filter)} · ${_filteredRows.length}'),
              style: text.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
                color: p.textTertiary,
              ),
            ),
            const Spacer(),
            if (_filter == 'all')
              _OrderToggle(
                mode: _order,
                onTap: _cycleOrder,
              ),
          ],
        ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _searchResult() {
    if (_hitMy.isEmpty && _hitAdded.isEmpty && _hitDict.isEmpty) {
      return _EmptyState(
        icon: Icons.search_off,
        title: '没找到「$_query」',
        note: '我的词表 $_myCount 词 / 离线词典 $_dictCount 词都没命中',
      );
    }
    return ListView(
      padding: ShellPadding.scroll(context),
      children: [
        if (_hitMy.isNotEmpty) ...[
          _GroupLabel('我的词表 · ${_hitMy.length}'),
          for (final e in _hitMy)
            WordRow(
              entry: e,
              box: _boxOf[e.wordKey] ?? 0,
              masked: _masked,
              revealed: _revealed.contains('w-${e.wordKey}'),
              onToggleMask: () => _toggleReveal('w-${e.wordKey}'),
              onTap: () => _openDetail(e.wordKey, displayWord: e.word),
            ),
          const SizedBox(height: 20),
        ],
        if (_hitAdded.isNotEmpty) ...[
          _GroupLabel('自加词 · ${_hitAdded.length}'),
          for (final e in _hitAdded)
            AddedRow(
              entry: e,
              box: _boxOf[e.word] ?? 0,
              masked: _masked,
              revealed: _revealed.contains('w-${e.word}'),
              onToggleMask: () => _toggleReveal('w-${e.word}'),
              onTap: () => _openDetail(e.word, displayWord: e.word),
              onRemove: () => _removeAdded(e.word, e.word),
            ),
          const SizedBox(height: 20),
        ],
        if (_hitDict.isNotEmpty) ...[
          _GroupLabel('离线词典 · ${_hitDict.length}'),
          for (final e in _hitDict)
            _DictRow(
              entry: e,
              masked: _masked,
              revealed: _revealed.contains('w-${e.word}'),
              onToggleMask: () => _toggleReveal('w-${e.word}'),
              onTap: () => _openDetail(e.word, displayWord: e.word),
            ),
        ],
      ],
    );
  }
}

class _TierWordRow extends StatelessWidget {
  const _TierWordRow({
    required this.data,
    required this.masked,
    required this.revealed,
    required this.onToggleMask,
    required this.onTap,
  });

  final TierWordRowData data;
  final bool masked;
  final bool revealed;
  final VoidCallback onToggleMask;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: BoxDot(box: data.box),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(data.wordKey, style: text.titleSmall),
                      if (data.phonetic.isNotEmpty)
                        Text(
                          '/${data.phonetic}/',
                          style: text.labelSmall?.copyWith(color: p.textTertiary),
                        ),
                      if (data.headword.isNotEmpty)
                        Text(
                          '挂靠 ${data.headword}',
                          style: text.labelSmall?.copyWith(
                            color: p.confFg,
                            fontSize: 12,
                          ),
                        ),
                      if (data.audioMiss)
                        Text(
                          '听觉漏词',
                          style: text.labelSmall?.copyWith(
                            color: p.confFg,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  _MeaningBlock(
                    text: data.meaning.replaceAll('\n', ' '),
                    masked: masked,
                    revealed: revealed,
                    onToggle: onToggleMask,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _OrderMode { original, random, addedAt }

class _OrderToggle extends StatelessWidget {
  const _OrderToggle({required this.mode, required this.onTap});

  final _OrderMode mode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final on = mode != _OrderMode.original;

    final (icon, label) = switch (mode) {
      _OrderMode.original => (Icons.format_list_numbered_rounded, '原序'),
      _OrderMode.random => (Icons.shuffle_rounded, '随机'),
      _OrderMode.addedAt => (Icons.schedule_rounded, '添加时间'),
    };

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            Icon(
              icon,
              size: 14,
              color: on ? p.textPrimary : p.textTertiary,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: text.labelSmall?.copyWith(
                color: on ? p.textPrimary : p.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class WordRow extends StatelessWidget {
  const WordRow({
    required this.entry,
    required this.onTap,
    required this.masked,
    required this.revealed,
    required this.onToggleMask,
    this.box = 0,
    super.key,
  });

  final WordEntry entry;
  final VoidCallback onTap;
  final bool masked;
  final int box;
  final bool revealed;
  final VoidCallback onToggleMask;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 34,
              child: Text(
                '${entry.no}',
                style: AppTheme.numeric(
                  text.labelSmall?.copyWith(color: p.textTertiary),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: BoxDot(box: box),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: Text(
                          entry.word,
                          style: text.titleSmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (entry.phonetic.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '/${entry.phonetic}/',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                text.labelSmall?.copyWith(color: p.textTertiary),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  _MeaningBlock(
                    text: entry.meaningPdf.replaceAll('\n', ' '),
                    masked: masked,
                    revealed: revealed,
                    onToggle: onToggleMask,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AddedRow extends StatelessWidget {
  const AddedRow({
    required this.entry,
    required this.onTap,
    required this.onRemove,
    required this.masked,
    required this.revealed,
    required this.onToggleMask,
    this.box = 0,
    super.key,
  });

  final DictEntry entry;
  final VoidCallback onTap;
  final VoidCallback onRemove;
  final bool masked;
  final bool revealed;
  final VoidCallback onToggleMask;
  final int box;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 34,
              child: Icon(Icons.bookmark_rounded, size: 12, color: p.textTertiary),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: BoxDot(box: box),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: Text(
                          entry.word,
                          style: text.titleSmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '自加',
                        style: text.labelSmall
                            ?.copyWith(color: p.textTertiary, fontSize: 12),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  _MeaningBlock(
                    text: entry.translation.replaceAll('\n', ' / '),
                    masked: masked,
                    revealed: revealed,
                    onToggle: onToggleMask,
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onRemove,
              tooltip: '从我的词表移除',
              icon: Icon(Icons.close, size: 15, color: p.textTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

class KilledRow extends StatelessWidget {
  const KilledRow({
    required this.entry,
    required this.masked,
    required this.revealed,
    required this.onToggleMask,
    required this.onRestore,
    super.key,
  });

  final KilledWord entry;
  final bool masked;
  final bool revealed;
  final VoidCallback onToggleMask;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 34,
            child: Icon(Icons.block_rounded, size: 12, color: p.textTertiary),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: BoxDot(box: entry.box),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: Text(
                        entry.word,
                        style: text.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (entry.phonetic.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '/${entry.phonetic}/',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              text.labelSmall?.copyWith(color: p.textTertiary),
                        ),
                      ),
                    ],
                    if (entry.isAdded) ...[
                      const SizedBox(width: 8),
                      Text(
                        '自加',
                        style: text.labelSmall?.copyWith(
                          color: p.textTertiary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                _MeaningBlock(
                  text: entry.meaning.replaceAll('\n', ' '),
                  masked: masked,
                  revealed: revealed,
                  onToggle: onToggleMask,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: ValueKey('restore-${entry.wordKey}'),
            onPressed: onRestore,
            style: TextButton.styleFrom(
              foregroundColor: p.textSecondary,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: Text(
              '恢复',
              style: text.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: p.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DictRow extends StatelessWidget {
  const _DictRow({
    required this.entry,
    required this.onTap,
    required this.masked,
    required this.revealed,
    required this.onToggleMask,
  });

  final DictEntry entry;
  final VoidCallback onTap;
  final bool masked;
  final bool revealed;
  final VoidCallback onToggleMask;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: Text(
                    entry.word,
                    style: text.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (entry.phonetic.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '/${entry.phonetic}/',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(color: p.textTertiary),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 3),
            _MeaningBlock(
              text: entry.translation.replaceAll('\n', ' / '),
              masked: masked,
              revealed: revealed,
              onToggle: onToggleMask,
            ),
          ],
        ),
      ),
    );
  }
}

class _MeaningBlock extends StatelessWidget {
  const _MeaningBlock({
    required this.text,
    required this.masked,
    required this.revealed,
    required this.onToggle,
  });

  final String text;
  final bool masked;
  final bool revealed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;

    if (!masked) {
      return Text(text, style: style, maxLines: 2, overflow: TextOverflow.ellipsis);
    }
    if (!revealed) return _MaskChineseLine(onTap: onToggle);
    return GestureDetector(
      onTap: onToggle,
      behavior: HitTestBehavior.opaque,
      child: Text(text, style: style, maxLines: 2, overflow: TextOverflow.ellipsis),
    );
  }
}

class _MaskChineseLine extends StatelessWidget {
  const _MaskChineseLine({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          Container(
            width: 96,
            height: 11,
            decoration: BoxDecoration(
              color: p.surfaceMuted,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '点一下显示',
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: p.textTertiary, fontSize: 12),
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
      padding: const EdgeInsets.only(bottom: 6),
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

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.note,
  });

  final IconData icon;
  final String title;
  final String note;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 34, color: p.textTertiary),
            const SizedBox(height: 14),
            Text(
              title,
              style: text.titleSmall?.copyWith(color: p.textSecondary),
            ),
            const SizedBox(height: 6),
            Text(note, style: text.bodySmall, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _LibCard extends StatelessWidget {
  const _LibCard({
    required this.label,
    required this.value,
    required this.unit,
    required this.note,
  });

  final String label;
  final String value;
  final String unit;
  final String note;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: p.divider, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: text.labelSmall?.copyWith(color: p.textTertiary)),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(value, style: AppTheme.numeric(text.headlineSmall)),
              const SizedBox(width: 3),
              Text(unit, style: text.labelSmall?.copyWith(color: p.textTertiary)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            note,
            style: text.labelSmall?.copyWith(fontSize: 12, color: p.textTertiary),
          ),
        ],
      ),
    );
  }
}
