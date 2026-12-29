import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_signals.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../app/widgets/box_badge.dart';
import '../../app/widgets/example_line.dart';
import '../../app/widgets/motion_kit.dart';
import '../../data/dao/settings_dao.dart';
import '../../data/dao/study_dao.dart';
import '../../data/examples/example_bank.dart';
import '../../data/models/study_card.dart';
import '../../data/models/word_example.dart';
import '../../data/study/study_mode.dart';
import '../../data/tts/speech.dart';

/// 纯听音盲测（v0.15.0）。
///
/// - **分块口音（Blocked）**：单轮整组固定 1 种口音（美音 / 英音，可手动切换、换组再换），
///   禁用逐题随机切换英/美音。
/// - 流程：**播音（隐藏英文与中文） → 停顿倒计时 → 揭晓 → 二元自评（「听出来了」/「未听出」）**。
/// - 点「未听出」自动标入「听觉漏词」并按 FSRS Again 调度；点「听出来了」清除待补漏词标记。
class BlindListenPage extends StatefulWidget {
  const BlindListenPage({
    this.debugCards,
    this.speak,
    this.setAccent,
    this.initialAccent,
    this.onRecord,
    this.pauseSeconds,
    super.key,
  });

  @visibleForTesting
  final List<StudyCard>? debugCards;

  @visibleForTesting
  final Future<bool> Function(String text)? speak;

  @visibleForTesting
  final Future<bool> Function(String localeTag)? setAccent;

  @visibleForTesting
  final BlindAccent? initialAccent;

  @visibleForTesting
  final Future<void> Function(StudyCard card, bool heard)? onRecord;

  @visibleForTesting
  final int? pauseSeconds;

  @override
  State<BlindListenPage> createState() => _BlindListenPageState();
}

enum _BlindStage { playing, paused, revealed }

class _BlindListenPageState extends State<BlindListenPage> {
  static const _dao = StudyDao();
  static const _settings = SettingsDao();

  late final Future<bool> Function(String) _speak =
      widget.speak ?? Speech.speak;
  late final Future<bool> Function(String) _setAccent =
      widget.setAccent ?? Speech.setAccent;

  List<StudyCard> _cards = const [];
  int _index = 0;
  int _heardCount = 0;
  int _missedCount = 0;
  final List<StudyCard> _missedWords = [];

  int _pauseSec = 2;
  int _remainingSec = 0;
  int _accentSeq = 0;
  bool _accentTouched = false;
  late BlindAccent _accent = widget.initialAccent ?? BlindAccent.us;
  String? _accentNotice;
  String? _error;
  _BlindStage _stage = _BlindStage.playing;
  WordExample? _example;
  bool _loading = true;
  bool _busy = false;
  Timer? _countdown;
  Timer? _playFallback;

  StudyCard? get _card =>
      _index >= 0 && _index < _cards.length ? _cards[_index] : null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _countdown?.cancel();
    _playFallback?.cancel();
    unawaited(Speech.stop());
    if (_accentTouched && widget.debugCards == null) {
      unawaited(Speech.setAccent(BlindAccent.us.localeTag));
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ExampleBank.ensureLoaded();
      final cards = widget.debugCards ?? await _dao.loadBlindQueue();
      final pause = widget.pauseSeconds ??
          (widget.debugCards != null ? 2 : await _settings.blindPauseSeconds());
      final accent = widget.initialAccent ??
          (widget.debugCards != null
              ? _accent
              : await _settings.blindAccent());
      final ok = await _setAccent(accent.localeTag);
      if (!mounted) return;
      setState(() {
        _cards = cards;
        _pauseSec = pause;
        _accent = accent;
        _accentNotice = ok || widget.debugCards != null
            ? null
            : '当前设备未安装${accent.label}语音包，沿用系统默认语音';
        _index = 0;
        _heardCount = 0;
        _missedCount = 0;
        _missedWords.clear();
        _loading = false;
      });
      if (_cards.isNotEmpty) _playCurrent();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '盲测词表加载失败，请重试。';
        _loading = false;
      });
    }
  }

  void _playCurrent() {
    final card = _card;
    if (card == null) return;
    _countdown?.cancel();
    _playFallback?.cancel();
    final examples = ExampleBank.forWord(card.wordKey);
    setState(() {
      _stage = _BlindStage.playing;
      _remainingSec = _pauseSec;
      _example = examples.isEmpty ? null : examples.first;
    });
    unawaited(
      _speak(card.word).whenComplete(() {
        if (!mounted || _stage != _BlindStage.playing) return;
        _startPauseCountdown();
      }),
    );
    // 兜底：若 TTS 未回调或被静音，短暂播音期后仍正常进入倒计时。
    _playFallback = Timer(const Duration(milliseconds: 650), () {
      if (mounted && _stage == _BlindStage.playing) {
        _startPauseCountdown();
      }
    });
  }

  void _startPauseCountdown() {
    _countdown?.cancel();
    _playFallback?.cancel();
    setState(() {
      _stage = _BlindStage.paused;
      _remainingSec = _pauseSec;
    });
    _countdown = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_remainingSec <= 1) {
        t.cancel();
        setState(() => _remainingSec = 0);
      } else {
        setState(() => _remainingSec--);
      }
    });
  }

  void _reveal() {
    _countdown?.cancel();
    _playFallback?.cancel();
    setState(() => _stage = _BlindStage.revealed);
  }

  void _replay() {
    final card = _card;
    if (card == null) return;
    unawaited(_speak(card.word));
  }

  Future<void> _switchAccent(BlindAccent next) async {
    if (next == _accent) return;
    final seq = ++_accentSeq;
    _accentTouched = true;
    setState(() {
      _accent = next;
      _accentNotice = null;
    });
    final ok = await _setAccent(next.localeTag);
    if (widget.debugCards == null) {
      unawaited(_settings.setBlindAccent(next).catchError((Object _) {}));
    }
    if (!mounted || seq != _accentSeq) return;
    if (!ok && widget.debugCards == null) {
      setState(() {
        _accentNotice = '当前设备未安装${next.label}语音包，沿用系统默认语音';
      });
    }
  }

  Widget _accentBar(BuildContext context, AppPalette p) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '本组口音（固定）',
          style: text.labelSmall?.copyWith(color: p.textTertiary),
        ),
        const SizedBox(height: 6),
        SlidingSegmented<BlindAccent>(
          items: [
            for (final acc in BlindAccent.values)
              (
                value: acc,
                label: acc.label,
                key: ValueKey('blind-accent-${acc.name}'),
              ),
          ],
          selected: _accent,
          onChanged: _switchAccent,
        ),
        if (_accentNotice != null) ...[
          const SizedBox(height: 6),
          Text(
            _accentNotice!,
            style: text.labelSmall?.copyWith(color: p.textTertiary),
          ),
        ],
      ],
    );
  }

  Future<void> _judge(bool heard) async {
    final card = _card;
    if (card == null || _busy) return;
    _busy = true;
    try {
      if (widget.onRecord != null) {
        await widget.onRecord!(card, heard);
      } else {
        await _dao.recordBlindResult(card: card, heard: heard);
        AppSignals.libraryUpdated();
      }
    } catch (_) {
      // 落库失败不阻断流程。
    } finally {
      _busy = false;
    }
    if (!mounted) return;
    setState(() {
      if (heard) {
        _heardCount++;
      } else {
        _missedCount++;
        _missedWords.add(card);
      }
      _index++;
    });
    if (_card != null) _playCurrent();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('听音盲测'),
        actions: [
          if (_cards.isNotEmpty && _card != null)
            Padding(
              padding: const EdgeInsets.only(right: 20),
              child: Center(
                child: Text(
                  '${_index + 1} / ${_cards.length}',
                  style: AppTheme.numeric(text.labelMedium)
                      .copyWith(color: p.textTertiary),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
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
                : _cards.isEmpty
                ? Center(
                    child: Text(
                      '暂无可盲测词条',
                      style: text.bodyMedium?.copyWith(color: p.textSecondary),
                    ),
                  )
                : _card == null
                    ? _summary(context, p)
                    : _quizBody(context, _card!, p),
      ),
    );
  }

  Widget _quizBody(BuildContext context, StudyCard card, AppPalette p) {
    final text = Theme.of(context).textTheme;
    final revealed = _stage == _BlindStage.revealed;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        _accentBar(context, p),
        const SizedBox(height: 12),
        Row(
          children: [
            if (card.audioMiss)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: p.confBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '听觉漏词',
                  style: text.labelSmall?.copyWith(
                    color: p.confFg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              )
            else if (card.bookLabel.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: p.surfaceMuted,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  card.bookLabel,
                  style: text.labelSmall?.copyWith(color: p.textSecondary),
                ),
              ),
            const Spacer(),
            if (card.box > 0) BoxBadge(box: card.box),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: p.divider, width: 0.5),
          ),
          child: revealed
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                card.word,
                                key: const ValueKey('blind-word'),
                                style: text.displaySmall,
                              ),
                              if (card.phonetic.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  '/${card.phonetic}/',
                                  style: text.bodyLarge
                                      ?.copyWith(color: p.textSecondary),
                                ),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('blind-replay'),
                          onPressed: _replay,
                          tooltip: '重听',
                          icon: Icon(
                            Icons.volume_up_rounded,
                            color: p.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Divider(height: 1, color: p.divider),
                    const SizedBox(height: 16),
                    Text(
                      card.meaning,
                      key: const ValueKey('blind-meaning'),
                      style: text.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.45,
                      ),
                    ),
                    if (_example != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: p.surfaceMuted,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: ExampleLine(example: _example!, dense: true),
                      ),
                    ],
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 6),
                    SonarPulseButton(
                      key: const ValueKey('blind-replay-hidden'),
                      active: _stage == _BlindStage.playing || _remainingSec > 0,
                      progress: _pauseSec <= 0
                          ? 0
                          : (_remainingSec / _pauseSec).clamp(0.0, 1.0),
                      onTap: _replay,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _stage == _BlindStage.playing
                          ? '正在播音…'
                          : (_remainingSec > 0
                              ? '停顿回忆中 · ${_remainingSec}s'
                              : '点击下方揭晓答案'),
                      key: const ValueKey('blind-status'),
                      style: AppTheme.numeric(text.bodyMedium)
                          .copyWith(color: p.textSecondary),
                    ),
                    const SizedBox(height: 6),
                  ],
                ),
        ),
        const SizedBox(height: 24),
        if (!revealed)
          FilledButton(
            key: const ValueKey('blind-reveal'),
            onPressed: _reveal,
            style: FilledButton.styleFrom(
              backgroundColor: p.primaryBtnBg,
              foregroundColor: p.primaryBtnFg,
              side: BorderSide(color: p.primaryBtnBorder),
              minimumSize: const Size.fromHeight(54),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: const Text('揭晓'),
          )
        else
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('blind-miss'),
                  onPressed: () => _judge(false),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: p.rateAgainBg,
                    foregroundColor: p.textPrimary,
                    side: BorderSide(color: p.rateAgainBorder),
                    minimumSize: const Size.fromHeight(56),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('未听出'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('blind-heard'),
                  onPressed: () => _judge(true),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: p.rateEasyBg,
                    foregroundColor: p.textPrimary,
                    side: BorderSide(color: p.rateEasyBorder),
                    minimumSize: const Size.fromHeight(56),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('听出来了'),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _summary(BuildContext context, AppPalette p) {
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: p.divider, width: 0.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('本轮盲测结束', style: text.titleLarge),
              const SizedBox(height: 14),
              Center(
                child: ScoreRevealRing(
                  percent: (_heardCount + _missedCount) == 0
                      ? 0
                      : (_heardCount * 100 / (_heardCount + _missedCount)).round(),
                  label: '本轮听出率',
                  size: 176,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('$_heardCount',
                            style: AppTheme.numeric(text.headlineMedium)),
                        Text('听出来了',
                            style: text.labelSmall
                                ?.copyWith(color: p.textTertiary)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('$_missedCount',
                            style: AppTheme.numeric(text.headlineMedium)),
                        Text('未听出',
                            style: text.labelSmall
                                ?.copyWith(color: p.textTertiary)),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_missedWords.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            '已标入听觉漏词（${_missedWords.length}）',
            style: text.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: p.textTertiary,
            ),
          ),
          const SizedBox(height: 8),
          for (final w in _missedWords)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.divider, width: 0.5),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(w.word, style: text.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          w.meaning,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(color: p.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => _speak(w.word),
                    icon: Icon(Icons.volume_up_outlined,
                        size: 18, color: p.textSecondary),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 20),
        _accentBar(context, p),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _load,
          child: const Text('再来一轮'),
        ),
        const SizedBox(height: 6),
        Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('返回学习'),
          ),
        ),
      ],
    );
  }
}
