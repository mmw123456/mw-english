import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/services.dart' show HapticFeedback, SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../../app/app_defaults.dart';
import '../../app/app_signals.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../app/theme/liquid_glass.dart';
import '../../app/widgets/box_badge.dart';
import '../../app/widgets/example_line.dart';
import '../../app/widgets/motion_kit.dart';
import '../../app/widgets/press_scale.dart';
import '../../data/dao/settings_dao.dart';
import '../../data/dao/study_dao.dart';
import '../../data/db/app_database.dart';
import '../../data/examples/example_bank.dart';
import '../../data/models/study_card.dart';
import '../../data/study/fsrs_scheduler.dart';
import '../../data/study/study_flow.dart';
import '../../data/study/study_mode.dart';
import '../../data/tts/speech.dart';
import '../lookup/lookup_page.dart';
import '../words/word_detail_page.dart';

/// 学习会话（v0.15.0）：
/// - 默认模式：**主动回忆翻卡**（无选项，翻面后 忘记/模糊/认识/熟知 4 档 FSRS-6 自评）；
/// - 副练习：**四选一**（答对记 Good，答错/不认识记 Again）；
/// - 内置 **35 分钟熔断**计时保护与 **A+D 双色主题**完整适配。
class StudySessionPage extends StatelessWidget {
  const StudySessionPage({
    this.onlyReview = false,
    this.initialMode = StudyMode.recall,
    this.debugSessionBuilder,
    this.debugOnRate,
    super.key,
  });

  final bool onlyReview;
  final StudyMode initialMode;

  @visibleForTesting
  final StudySession Function()? debugSessionBuilder;

  @visibleForTesting
  final void Function(StudyCard card, RecallRating rating)? debugOnRate;

  @override
  Widget build(BuildContext context) {
    return _StudySessionView(
      onlyReview: onlyReview,
      initialMode: initialMode,
      debugSessionBuilder: debugSessionBuilder,
      debugOnRate: debugOnRate,
    );
  }
}

class _StudySessionView extends StatefulWidget {
  const _StudySessionView({
    required this.onlyReview,
    required this.initialMode,
    this.debugSessionBuilder,
    this.debugOnRate,
  });

  final bool onlyReview;
  final StudyMode initialMode;
  final StudySession Function()? debugSessionBuilder;
  final void Function(StudyCard card, RecallRating rating)? debugOnRate;

  @override
  State<_StudySessionView> createState() => _StudySessionPageState();
}

class _PendingRecall {
  const _PendingRecall({
    required this.card,
    required this.rating,
    required this.prevIndex,
    required this.prevQueueLen,
    required this.prevNewDone,
    required this.prevReviewDone,
    required this.prevFirstRight,
    required this.prevFirstWrong,
    required this.prevRequeueCount,
    required this.requeuedSlot,
  });

  final StudyCard card;
  final RecallRating rating;
  final int prevIndex;
  final int prevQueueLen;
  final int prevNewDone;
  final int prevReviewDone;
  final int prevFirstRight;
  final int prevFirstWrong;
  final int prevRequeueCount;
  final int? requeuedSlot;
}

class _StudySessionPageState extends State<_StudySessionView>
    with WidgetsBindingObserver {
  static const _dao = StudyDao();
  static const _settings = SettingsDao();
  static final FsrsScheduler _fsrs = FsrsScheduler();

  final List<StudyCard> _queue = [];
  final Map<String, int> _requeued = {};
  final Set<String> _spokenCards = <String>{};

  StudySession? _session;
  String? _error;
  bool _loading = true;
  late StudyMode _mode = widget.initialMode;

  int _index = 0;
  bool _revealed = false;
  CardProgress _progress = CardProgress();
  bool _busy = false;
  bool _dirty = false;
  bool _vanishing = false;
  int _vanishTick = 0;
  RecallRating? _exitingRating;
  bool _deckRising = false;
  bool _enterFromUndo = false;
  int _easySparkTick = 0;
  int _progressPulseTick = 0;
  bool _progressEasySheen = false;
  bool _speaking = false;
  bool _showQueuePlus = false;
  String? _feedbackText;
  RecallRating? _feedbackRating;
  int _feedbackTick = 0;
  _PendingRecall? _pendingRecall;
  int _recallFxTick = 0;
  RecallRating? _recallFxRating;

  Timer? _advanceTimer;
  Timer? _studyTimer;
  Timer? _pendingCommitTimer;
  Timer? _rateExitTimer;
  Timer? _feedbackTimer;
  Timer? _plusTimer;
  Timer? _speakWaveTimer;
  Timer? _vanishTimer;
  String _studyDayKey = StudyDao.dayKey(DateTime.now());
  int _unsavedSeconds = 0;
  int _baseTodaySeconds = 0;
  bool _softRemindedNotified = false;
  bool _meltdownNotified = false;

  bool _entrance = true;
  bool _autoSpeakEnabled = true;

  int _newDone = 0;
  int _reviewDone = 0;
  int _firstRight = 0;
  int _firstWrong = 0;

  StudyCard? get _card => _index < _queue.length ? _queue[_index] : null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _startStudyTimer();
  }

  void _startStudyTimer() {
    if (widget.debugSessionBuilder != null) return;
    _studyTimer?.cancel();
    _studyTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      final today = StudyDao.dayKey(DateTime.now());
      if (today != _studyDayKey) {
        _studyDayKey = today;
        _unsavedSeconds = 0;
        _baseTodaySeconds = 0;
        _softRemindedNotified = false;
        _meltdownNotified = false;
      }
      _unsavedSeconds += 30;
      _flushStudyTime();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.debugSessionBuilder != null) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _studyTimer?.cancel();
      _studyTimer = null;
      unawaited(_flushPendingRecall());
      unawaited(_flushStudyTime());
    } else if (state == AppLifecycleState.resumed) {
      final today = StudyDao.dayKey(DateTime.now());
      if (today != _studyDayKey) {
        _studyDayKey = today;
        _unsavedSeconds = 0;
        _baseTodaySeconds = 0;
        if (mounted) {
          setState(() {
            _softRemindedNotified = false;
            _meltdownNotified = false;
          });
        }
      }
      _startStudyTimer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _advanceTimer?.cancel();
    _studyTimer?.cancel();
    _pendingCommitTimer?.cancel();
    _rateExitTimer?.cancel();
    _feedbackTimer?.cancel();
    _plusTimer?.cancel();
    _speakWaveTimer?.cancel();
    _vanishTimer?.cancel();
    final pending = _pendingRecall;
    _pendingRecall = null;
    if (pending != null && widget.debugSessionBuilder == null) {
      unawaited(_commitPendingRecord(pending, updateUi: false));
    }
    unawaited(Speech.stop());
    if (widget.debugSessionBuilder == null && _unsavedSeconds > 0) {
      unawaited(_settings.addStudySeconds(_unsavedSeconds).catchError((Object _) => 0));
    }
    super.dispose();
  }

  Future<void> _flushStudyTime() async {
    if (_unsavedSeconds <= 0) return;
    final delta = _unsavedSeconds;
    _unsavedSeconds = 0;
    try {
      final total = await _settings.addStudySeconds(delta);
      _dirty = true;
      if (!mounted) return;
      final melted = isSessionMeltedDown(
        elapsedSeconds: total,
        limitMinutes: AppDefaults.sessionMeltdownMinutes,
      );
      final softReminded = isSessionSoftReminded(
        elapsedSeconds: total,
        remindMinutes: AppDefaults.sessionSoftRemindMinutes,
        meltdownMinutes: AppDefaults.sessionMeltdownMinutes,
      );
      if ((melted && !_meltdownNotified) ||
          (softReminded && !_softRemindedNotified)) {
        setState(() {
          _meltdownNotified = melted;
          _softRemindedNotified = softReminded;
        });
      }
    } catch (_) {
      // 写库失败回补未落盘秒数，防丢失。
      _unsavedSeconds += delta;
    }
  }

  Future<void> _load() async {
    try {
      final injected = widget.debugSessionBuilder;
      await ExampleBank.ensureLoaded();
      final session = injected != null
          ? injected()
          : await _dao.buildSession(onlyReview: widget.onlyReview);
      var autoSpeak = true;
      var secs = 0;
      if (injected == null) {
        try {
          autoSpeak = await _settings.autoSpeak();
          secs = await _settings.dailyStudySeconds();
        } catch (_) {}
      }
      if (!mounted) return;
      _baseTodaySeconds = secs;
      setState(() {
        _session = session;
        _autoSpeakEnabled = autoSpeak;
        _softRemindedNotified = isSessionSoftReminded(
          elapsedSeconds: _baseTodaySeconds,
          remindMinutes: AppDefaults.sessionSoftRemindMinutes,
          meltdownMinutes: AppDefaults.sessionMeltdownMinutes,
        );
        _meltdownNotified = isSessionMeltedDown(
          elapsedSeconds: _baseTodaySeconds,
          limitMinutes: AppDefaults.sessionMeltdownMinutes,
        );
        _queue
          ..clear()
          ..addAll(session.cards);
        _loading = false;
      });
      _autoSpeak();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is DatabaseUnavailable ? '词库打不开' : '学习记录读取失败';
        _loading = false;
      });
    }
  }

  Future<void> _flushPendingRecall() async {
    _pendingCommitTimer?.cancel();
    _pendingCommitTimer = null;
    final pending = _pendingRecall;
    if (pending == null) return;
    if (mounted) {
      setState(() => _pendingRecall = null);
    } else {
      _pendingRecall = null;
    }
    if (widget.debugSessionBuilder == null) {
      await _commitPendingRecord(pending, updateUi: mounted);
    }
  }

  Future<void> _commitPendingRecord(
    _PendingRecall pending, {
    required bool updateUi,
  }) async {
    try {
      final result = await _dao.answerWithRating(
        card: pending.card,
        rating: pending.rating,
        questionType: 'recall',
      );
      if (!updateUi || !mounted) return;
      final slot = pending.requeuedSlot;
      if (slot == null) return;
      if (pending.rating == RecallRating.again && result.retest) {
        final fresh = await _dao.rebuildCard(pending.card.wordKey);
        if (fresh != null &&
            mounted &&
            slot < _queue.length &&
            _queue[slot].wordKey == pending.card.wordKey) {
          setState(() => _queue[slot] = fresh);
        }
      } else if (slot > _index &&
          slot < _queue.length &&
          _queue[slot].wordKey == pending.card.wordKey) {
        setState(() {
          _queue.removeAt(slot);
          _requeued[pending.card.wordKey] = pending.prevRequeueCount;
        });
      }
    } catch (_) {
      // 落库失败不阻断学习流。
    }
  }

  void _undoLastRecall() {
    final pending = _pendingRecall;
    if (pending == null) return;
    _pendingCommitTimer?.cancel();
    _pendingCommitTimer = null;
    _rateExitTimer?.cancel();
    _rateExitTimer = null;
    _feedbackTimer?.cancel();
    _plusTimer?.cancel();

    setState(() {
      _pendingRecall = null;
      if (pending.requeuedSlot != null &&
          pending.prevQueueLen <= _queue.length) {
        _queue.length = pending.prevQueueLen;
        _requeued[pending.card.wordKey] = pending.prevRequeueCount;
      }
      _index = pending.prevIndex;
      _newDone = pending.prevNewDone;
      _reviewDone = pending.prevReviewDone;
      _firstRight = pending.prevFirstRight;
      _firstWrong = pending.prevFirstWrong;
      _revealed = true;
      _busy = false;
      _exitingRating = null;
      _deckRising = false;
      _enterFromUndo = true;
      _feedbackText = null;
      _showQueuePlus = false;
      _progressPulseTick++;
      _progressEasySheen = false;
    });
  }

  String _feedbackLabel(RecallRating rating, String intervalLabel) {
    final iv = intervalLabel.isEmpty ? '' : ' · $intervalLabel';
    return switch (rating) {
      RecallRating.again => '稍后重测',
      RecallRating.hard => '巩固$iv',
      RecallRating.good => '稳步$iv',
      RecallRating.easy => '熟知$iv',
    };
  }

  int _exitDurationMs(RecallRating rating) => switch (rating) {
        RecallRating.again => 320,
        RecallRating.hard => 310,
        RecallRating.good => 290,
        RecallRating.easy => 270,
      };

  Future<void> _rateRecall(RecallRating rating) async {
    final card = _card;
    if (card == null || _busy) return;
    await _flushPendingRecall();
    if (!mounted) return;

    unawaited(
      rating == RecallRating.again
          ? HapticFeedback.mediumImpact()
          : HapticFeedback.lightImpact(),
    );

    final fsrsCard = card.fsrsCard ?? FsrsScheduler.newCard(card.wordKey);
    final previews = _fsrs.previewLabels(fsrsCard);
    final isAgain = rating == RecallRating.again;
    final prevRequeueCount = _requeued[card.wordKey] ?? 0;
    final canRequeue = isAgain && prevRequeueCount < 2;
    final prevQueueLen = _queue.length;
    final requeuedSlot = canRequeue ? _queue.length : null;

    final pending = _PendingRecall(
      card: card,
      rating: rating,
      prevIndex: _index,
      prevQueueLen: prevQueueLen,
      prevNewDone: _newDone,
      prevReviewDone: _reviewDone,
      prevFirstRight: _firstRight,
      prevFirstWrong: _firstWrong,
      prevRequeueCount: prevRequeueCount,
      requeuedSlot: requeuedSlot,
    );

    final disableAnim = MediaQuery.disableAnimationsOf(context);
    setState(() {
      if (card.isNew) {
        _newDone++;
      } else {
        _reviewDone++;
      }
      if (isAgain) {
        _firstWrong++;
      } else {
        _firstRight++;
      }
      if (canRequeue) {
        _requeued[card.wordKey] = prevRequeueCount + 1;
        _queue.add(card);
        _showQueuePlus = true;
      }
      _pendingRecall = pending;
      _recallFxRating = rating;
      _recallFxTick++;
      _feedbackRating = rating;
      _feedbackText = _feedbackLabel(rating, previews[rating] ?? '');
      _feedbackTick++;
      _progressPulseTick++;
      _progressEasySheen = rating == RecallRating.easy;
      _busy = true;
      _dirty = true;
      _enterFromUndo = false;
      if (!disableAnim) {
        _exitingRating = rating;
        _deckRising = true;
        if (rating == RecallRating.easy) _easySparkTick++;
      }
    });

    if (widget.debugOnRate != null) {
      widget.debugOnRate!(card, rating);
    }

    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(const Duration(milliseconds: 680), () {
      if (mounted) setState(() => _feedbackText = null);
    });
    if (canRequeue) {
      _plusTimer?.cancel();
      _plusTimer = Timer(const Duration(milliseconds: 780), () {
        if (mounted) setState(() => _showQueuePlus = false);
      });
    }

    _pendingCommitTimer?.cancel();
    _pendingCommitTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) unawaited(_flushPendingRecall());
    });

    if (disableAnim) {
      _next();
      return;
    }

    _rateExitTimer?.cancel();
    _rateExitTimer = Timer(Duration(milliseconds: _exitDurationMs(rating)), () {
      if (!mounted) return;
      _exitingRating = null;
      _deckRising = false;
      _next();
    });
  }

  Future<void> _tap(int i) async {
    final card = _card;
    if (card == null || _busy) return;

    final tap = _progress.tap(i, card.answerIndex);
    if (tap == CardTap.ignored) return;

    if (tap == CardTap.wrong) {
      unawaited(HapticFeedback.mediumImpact());
      setState(() => _firstWrong++);
      _busy = true;
      try {
        final result = await _dao.answer(card: card, correct: false);
        if (result.retest) await _requeue(card);
      } catch (_) {} finally {
        _busy = false;
      }
      return;
    }

    unawaited(HapticFeedback.lightImpact());
    setState(() {
      if (card.isNew) {
        _newDone++;
      } else {
        _reviewDone++;
      }
      if (tap == CardTap.correctFirstTry) _firstRight++;
    });

    _advanceTimer?.cancel();
    _advanceTimer = Timer(const Duration(milliseconds: 500), () {
      if (mounted) _afterCorrect(card);
    });

    if (tap == CardTap.correctFirstTry) {
      unawaited(_recordCorrect(card));
    }
  }

  Future<void> _tapUnknown() async {
    final card = _card;
    if (card == null || _busy) return;

    if (_progress.markUnknown()) {
      setState(() => _firstWrong++);
      _busy = true;
      try {
        final result = await _dao.answer(card: card, correct: false);
        if (result.retest) await _requeue(card);
      } catch (_) {} finally {
        _busy = false;
      }
      if (!mounted) return;
    }
    await _openDetailThenNext(card);
  }

  Future<void> _recordCorrect(StudyCard card) async {
    try {
      final result = await _dao.answer(card: card, correct: true);
      if (result.retest) await _requeue(card);
    } catch (_) {}
  }

  Future<void> _tapKill() async {
    final card = _card;
    if (card == null || _busy) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('斩掉这个词？'),
        content: Text(
          '「${card.word}」会移出学习与复习队列，词库里仍保留，'
          '可在词库「已斩」里恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('斩词'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    _busy = true;
    await _flushPendingRecall();
    if (!mounted) return;
    try {
      await _dao.kill(card.wordKey);
      _dirty = true;
      AppSignals.libraryUpdated();
    } catch (_) {
      _busy = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('斩词没写进库，稍后再试')),
        );
      }
      return;
    }
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _dropWord(card.wordKey);
      return;
    }
    setState(() {
      _vanishing = true;
      _vanishTick++;
    });
    final wordKey = card.wordKey;
    _vanishTimer?.cancel();
    _vanishTimer = Timer(const Duration(milliseconds: 520), () {
      if (mounted) _dropWord(wordKey);
    });
  }

  void _dropWord(String wordKey) {
    if (!mounted) return;
    setState(() {
      _queue.removeWhere((c) => c.wordKey == wordKey);
      _progress = CardProgress();
      _revealed = false;
      _busy = false;
      _vanishing = false;
      _entrance = true;
      if (_index > _queue.length) _index = _queue.length;
    });
    _autoSpeak();
  }

  Future<void> _requeue(StudyCard card) async {
    final times = _requeued[card.wordKey] ?? 0;
    if (times >= 2) return;
    _requeued[card.wordKey] = times + 1;
    try {
      final fresh = await _dao.rebuildCard(card.wordKey);
      if (fresh == null || !mounted) return;
      setState(() => _queue.add(fresh));
    } catch (_) {}
  }

  void _afterCorrect(StudyCard card) {
    final exit = exitAfterCorrect(hadWrong: _progress.recordedWrong);
    if (exit == CardExit.detail) {
      _openDetailThenNext(card);
    } else {
      _next();
    }
  }

  Future<void> _openDetailThenNext(StudyCard card) async {
    final killed = await _openDetail(card.wordKey, showNext: true);
    if (!mounted) return;
    if (killed) {
      _dropWord(card.wordKey);
    } else {
      _next();
    }
  }

  void _next() {
    if (!mounted) return;
    _advanceTimer?.cancel();
    setState(() {
      _index++;
      _revealed = false;
      _progress = CardProgress();
      _busy = false;
      _exitingRating = null;
      _deckRising = false;
      _enterFromUndo = false;
      _entrance = false;
    });
    _autoSpeak();
  }

  void _autoSpeak() {
    final card = _card;
    if (card == null || !_autoSpeakEnabled) return;
    if (!_spokenCards.add('$_index:${card.wordKey}')) return;
    unawaited(Speech.speak(card.word));
  }

  void _switchMode(StudyMode next) {
    // 正在异步写库或四选一 500ms 过渡期禁止切模式，防重复计分与跳卡。
    if (_busy || _progress.resolved) return;
    _advanceTimer?.cancel();
    unawaited(_flushPendingRecall());
    setState(() {
      _mode = next;
      _revealed = false;
      _progress = CardProgress();
    });
  }

  Future<void> _speak(String text) async {
    _speakWaveTimer?.cancel();
    if (mounted) setState(() => _speaking = true);
    _speakWaveTimer = Timer(const Duration(milliseconds: 850), () {
      if (mounted) setState(() => _speaking = false);
    });
    final ok = await Speech.speak(text);
    if (!ok && mounted) {
      _speakWaveTimer?.cancel();
      setState(() => _speaking = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('当前设备未检测到可用的英文语音引擎'),
          action: SnackBarAction(
            label: '语音设置',
            onPressed: () {
              unawaited(Speech.openSettings());
            },
          ),
        ),
      );
    }
  }

  Future<void> _openLookup() async {
    _advanceTimer?.cancel();
    await Navigator.of(context).push<void>(
      SmoothPageRoute<void>(builder: (_) => const LookupPage()),
    );
  }

  Future<bool> _openDetail(String wordKey, {bool showNext = false}) async {
    _advanceTimer?.cancel();
    await Navigator.of(context).push<void>(
      SmoothPageRoute<void>(
        builder: (_) => WordDetailPage(
          wordKey: wordKey,
          showNext: showNext,
          revealChinese: true,
        ),
      ),
    );
    if (!mounted) return false;
    try {
      return await _dao.isKilled(wordKey);
    } catch (_) {
      return false;
    }
  }

  Future<void> _openDetailFromTop(String wordKey) async {
    await _flushPendingRecall();
    final killed = await _openDetail(wordKey);
    if (!mounted || !killed) return;
    _dirty = true;
    AppSignals.libraryUpdated();
    _dropWord(wordKey);
  }

  Future<void> _close() async {
    await _flushPendingRecall();
    if (widget.debugSessionBuilder == null && _unsavedSeconds > 0) {
      await _flushStudyTime();
    }
    if (!mounted) return;
    Navigator.of(context).pop(_dirty || _index > 0);
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final total = _queue.length;
    final value = total == 0 ? 0.0 : (_index / total).clamp(0.0, 1.0);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: p.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: p.background,
        body: Stack(
          children: [
            const Positioned.fill(child: LiquidGlassBackdrop()),
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: StudyTopCapsule(
                        label: _title(),
                        center: _card != null && !_loading && _error == null
                            ? _buildRollingProgress(p)
                            : null,
                        onClose: _close,
                        onDetail: _card != null && !_progress.resolved
                            ? () => _openDetailFromTop(_card!.wordKey)
                            : null,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: StudyProgressLine(
                        value: value,
                        pulseTick: _progressPulseTick,
                        easySheen: _progressEasySheen,
                      ),
                    ),
                    if (_meltdownNotified || _softRemindedNotified)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: p.surface.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: p.divider, width: 0.5),
                          ),
                          child: Text(
                            _meltdownNotified
                                ? '今日已满 ${AppDefaults.sessionMeltdownMinutes} 分钟，后续新词已暂停。'
                                : '已专注满 ${AppDefaults.sessionSoftRemindMinutes} 分钟，可随时收尾留给真实输入与产出；满 ${AppDefaults.sessionMeltdownMinutes} 分钟新词暂停。',
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: p.textSecondary),
                          ),
                        ),
                      ),
                    const SizedBox(height: 22),
                    Expanded(child: _body(p)),
                  ],
                ),
              ),
            ),
            if (_pendingRecall != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 20,
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: _UndoCapsule(
                      key: const ValueKey('recall-undo-toast'),
                      label: '已记为「${_pendingRecall!.rating.label}」',
                      onUndo: _undoLastRecall,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRollingProgress(AppPalette p) {
    final style = AppTheme.numeric(
      Theme.of(context).textTheme.labelSmall?.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
    );
    return Semantics(
      label: '${_index + 1} / ${_queue.length}',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RollingCounterText(value: _index + 1, style: style),
          Text(' / ', style: style),
          RollingCounterText(value: _queue.length, style: style),
          AnimatedOpacity(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            opacity: _showQueuePlus ? 1.0 : 0.0,
            child: _showQueuePlus
                ? Padding(
                    padding: const EdgeInsets.only(left: 5),
                    child: Text(
                      '+1',
                      key: const ValueKey('queue-plus-badge'),
                      style: style.copyWith(
                        fontSize: 12,
                        color: p.wrongPink,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  String _title() {
    if (_loading) return '';
    if (_session == null || _session!.isEmpty) return '学习';
    if (_card == null) return '完成';
    return '${_index + 1} / ${_queue.length}';
  }

  Widget _body(AppPalette p) {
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
      return Center(
        child: Text(
          _error!,
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: p.textSecondary),
        ),
      );
    }
    if (_session == null || _session!.isEmpty) return _emptyState(p);
    final card = _card;
    if (card == null) return _summary();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 32),
      child: _mode == StudyMode.recall
          ? _recallBody(card, p)
          : _choiceBody(card, p),
    );
  }

  Widget _emptyState(AppPalette p) {
    final text = Theme.of(context).textTheme;
    final gap = _session?.quota.gapDays ?? 0;
    final melted = _session?.quota.meltedDown ?? false;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline_rounded,
                size: 42, color: p.textPrimary),
            const SizedBox(height: 16),
            Text(
              melted ? '今日已满 35 分钟' : '今天没有要学的词',
              style: text.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              melted
                  ? '新词配额已归零，好好休息，明天继续。'
                  : (gap >= 3
                      ? '断档 $gap 天，今天的复习已经清完。明天继续。'
                      : '复习清完了，新词配额也用完了。明天再来。'),
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: p.textSecondary),
            ),
            const SizedBox(height: 24),
            GlassSurface(
              onTap: _close,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
              child: Text('返回', style: text.labelLarge),
            ),
          ],
        ),
      ),
    );
  }

  /// 主动回忆翻卡（默认主模式，无选项，4 档 FSRS-6 自评）。
  Widget _recallBody(StudyCard card, AppPalette p) {
    final text = Theme.of(context).textTheme;
    final fsrsCard = card.fsrsCard ?? FsrsScheduler.newCard(card.wordKey);
    final previews = _fsrs.previewLabels(fsrsCard);
    final examples = ExampleBank.forWord(card.wordKey);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            StudyTagPill(label: _badgeLabel(card), emphasized: true),
            if (card.bookLabel.isNotEmpty) ...[
              const SizedBox(width: 8),
              StudyTagPill(label: card.bookLabel),
            ],
            const Spacer(),
            if (card.box > 0) BoxBadge(box: card.box),
          ],
        ),
        const SizedBox(height: 16),
        Stack(
          clipBehavior: Clip.none,
          children: [
            // 双层叠卡层次（+2 / +1 提示队列仍有后续词条，离场时阻尼升起接棒）
            if (_index + 2 < _queue.length)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 300),
                    curve: Curves.easeOutBack,
                    transformAlignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..translateByDouble(0.0, _deckRising ? 8.0 : 16.0, 0.0, 1.0)
                      ..scaleByDouble(
                        _deckRising ? 0.96 : 0.92,
                        _deckRising ? 0.96 : 0.92,
                        1.0,
                        1.0,
                      ),
                    decoration: BoxDecoration(
                      color: p.surface.withValues(
                        alpha: p.isDark
                            ? (_deckRising ? 0.56 : 0.34)
                            : (_deckRising ? 0.72 : 0.44),
                      ),
                      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                      border: Border.all(color: p.divider, width: 0.5),
                    ),
                  ),
                ),
              ),
            if (_index + 1 < _queue.length)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 300),
                    curve: Curves.easeOutBack,
                    transformAlignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..translateByDouble(0.0, _deckRising ? 0.0 : 8.0, 0.0, 1.0)
                      ..scaleByDouble(
                        _deckRising ? 1.0 : 0.96,
                        _deckRising ? 1.0 : 0.96,
                        1.0,
                        1.0,
                      ),
                    decoration: BoxDecoration(
                      color: p.surface.withValues(
                        alpha: p.isDark
                            ? (_deckRising ? 0.96 : 0.58)
                            : (_deckRising ? 0.96 : 0.74),
                      ),
                      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                      border: Border.all(color: p.divider, width: 0.5),
                    ),
                  ),
                ),
              ),
            AnimatedOpacity(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              opacity: _vanishing ? 0.0 : 1.0,
              child: AnimatedScale(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 240),
                scale: _vanishing ? 0.94 : 1.0,
                child: _RecallCardTransition(
                  exitingRating: _exitingRating,
                  enterFromUndo: _enterFromUndo,
                  cardKey: '${card.wordKey}-$_index',
                  child: FlipCard3D(
                    key: ValueKey('recall-flip-${card.wordKey}'),
                    flipped: _revealed,
                  front: Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 248),
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                      border: Border.all(color: p.divider, width: 0.5),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (card.familyWords.isNotEmpty) ...[
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        for (final fam in card.familyWords.take(2))
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: p.surfaceMuted,
                                              borderRadius: BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              '同族 $fam',
                                              style: text.labelSmall?.copyWith(
                                                color: p.textSecondary,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                  ],
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(card.word, style: text.displaySmall),
                                  ),
                                  if (card.phonetic.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      '/${card.phonetic}/',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodyLarge?.copyWith(color: p.textSecondary),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Column(
                              children: [
                                SpeakWaveButton(
                                  key: const ValueKey('recall-speak'),
                                  speaking: _speaking,
                                  onTap: () => _speak(card.word),
                                  iconColor: p.textPrimary,
                                ),
                                IconButton(
                                  key: const ValueKey('card-lookup'),
                                  onPressed: _openLookup,
                                  tooltip: '查词',
                                  icon: Icon(
                                    Icons.search_rounded,
                                    size: 20,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          child: Center(
                            child: Text(
                              '先心默核心意思，再点下方翻面',
                              key: const ValueKey('recall-front-hint'),
                              style: text.bodySmall?.copyWith(color: p.textTertiary),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  back: Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 248),
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                      border: Border.all(color: p.divider, width: 0.5),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      card.word,
                                      style: text.headlineSmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (card.phonetic.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      '/${card.phonetic}/',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodySmall?.copyWith(color: p.textSecondary),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            SpeakWaveButton(
                              speaking: _speaking,
                              onTap: () => _speak(card.word),
                              iconColor: p.textPrimary,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Divider(height: 1, color: p.divider),
                        const SizedBox(height: 12),
                        // 主动回忆翻面优先展示完整常用多词性义项（修复旧 PDF 截断缺常用义）
                        Text(
                          card.meaningEcdict.isNotEmpty
                              ? card.meaningEcdict
                              : card.meaning,
                          key: const ValueKey('recall-meaning'),
                          style: text.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            height: 1.5,
                          ),
                        ),
                        if (examples.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: p.surfaceMuted,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: ExampleLine(example: examples.first, dense: true),
                          ),
                        ],
                        if (card.confusable.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: p.confBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '易混 · ${card.confusable}',
                              style: text.labelSmall?.copyWith(
                                color: p.confFg,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              ),
            ),
            Positioned.fill(
              left: -16,
              right: -16,
              top: -16,
              bottom: -16,
              child: VanishParticleOverlay(triggerKey: _vanishTick),
            ),
            Positioned.fill(
              left: -24,
              right: -24,
              top: -24,
              bottom: -24,
              child: EasySparkOverlay(triggerKey: _easySparkTick),
            ),
            if (_feedbackText != null && _feedbackRating != null)
              Positioned(
                top: 10,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: _CardFeedbackPill(
                      key: ValueKey('fb-$_feedbackTick'),
                      label: _feedbackText!,
                      rating: _feedbackRating!,
                      palette: p,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        if (!_revealed)
          SizedBox(
            width: double.infinity,
            child: PressScale(
              child: p.isDark
                  ? FilledButton(
                      key: const ValueKey('recall-reveal-btn'),
                      onPressed: () => setState(() => _revealed = true),
                      style: FilledButton.styleFrom(
                        backgroundColor: p.primaryBtnBg,
                        foregroundColor: p.primaryBtnFg,
                        minimumSize: const Size.fromHeight(54),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: const Text('显示释义'),
                    )
                  : GlassSurface(
                      key: const ValueKey('recall-reveal-btn'),
                      onTap: () => setState(() => _revealed = true),
                      radius: 18,
                      blur: 0,
                      tintColor: p.ringOrange,
                      tintAlpha: 0.12,
                      minHeight: 54,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Center(
                        child: Text(
                          '显示释义',
                          style: text.labelLarge?.copyWith(
                            color: p.primaryBtnFg,
                          ),
                        ),
                      ),
                    ),
            ),
          )
        else
          // 2×2 大热区评分网格（错落弹簧入场 + 4 档专属语义图标与微动效）
          Column(
            key: ValueKey('rate-grid-${card.wordKey}-$_index'),
            children: [
              Row(
                children: [
                  Expanded(
                    child: _StaggerRateItem(
                      index: 0,
                      child: _RateButton(
                        rating: RecallRating.again,
                        intervalLabel: previews[RecallRating.again] ?? '',
                        palette: p,
                        fxTick: _recallFxRating == RecallRating.again
                            ? _recallFxTick
                            : 0,
                        onTap: _busy ? null : () => _rateRecall(RecallRating.again),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StaggerRateItem(
                      index: 1,
                      child: _RateButton(
                        rating: RecallRating.hard,
                        intervalLabel: previews[RecallRating.hard] ?? '',
                        palette: p,
                        fxTick: _recallFxRating == RecallRating.hard
                            ? _recallFxTick
                            : 0,
                        onTap: _busy ? null : () => _rateRecall(RecallRating.hard),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _StaggerRateItem(
                      index: 2,
                      child: _RateButton(
                        rating: RecallRating.good,
                        intervalLabel: previews[RecallRating.good] ?? '',
                        palette: p,
                        fxTick: _recallFxRating == RecallRating.good
                            ? _recallFxTick
                            : 0,
                        onTap: _busy ? null : () => _rateRecall(RecallRating.good),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StaggerRateItem(
                      index: 3,
                      child: _RateButton(
                        rating: RecallRating.easy,
                        intervalLabel: previews[RecallRating.easy] ?? '',
                        palette: p,
                        fxTick: _recallFxRating == RecallRating.easy
                            ? _recallFxTick
                            : 0,
                        onTap: _busy ? null : () => _rateRecall(RecallRating.easy),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _SecondaryActionPill(
                icon: Icons.block_rounded,
                label: '斩词',
                palette: p,
                onTap: _tapKill,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SecondaryActionPill(
                key: const ValueKey('switch-to-choice-btn'),
                icon: Icons.quiz_outlined,
                label: '切到四选一',
                palette: p,
                onTap: () => _switchMode(StudyMode.choice),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _choiceBody(StudyCard card, AppPalette p) {
    final text = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            StudyTagPill(label: _badgeLabel(card), emphasized: true),
            const Spacer(),
            if (card.box > 0) BoxBadge(box: card.box),
          ],
        ),
        const SizedBox(height: 18),
        _SpringIn(
          key: ValueKey('word-${card.wordKey}'),
          animate: _entrance,
          child: StudyWordCard(
            card: card,
            onSpeak: () => _speak(card.word),
            onLookup: _openLookup,
          ),
        ),
        const SizedBox(height: 20),
        if (card.options.isEmpty)
          _brokenCard(p)
        else ...[
          Text(
            '选出正确的中文意思',
            style: text.labelMedium?.copyWith(color: p.textSecondary),
          ),
          const SizedBox(height: 8),
          _optionGrid(card),
          if (!_progress.resolved) ...[
            const SizedBox(height: 20),
            _SpringIn(
              key: ValueKey('actions-${card.wordKey}'),
              animate: _entrance,
              delayMs: 190,
              child: Row(
                children: [
                  Expanded(
                    child: GlassSurface(
                      onTap: _tapUnknown,
                      minHeight: 48,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: Text(
                          '不认识',
                          style: text.labelLarge?.copyWith(color: p.textPrimary),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GlassSurface(
                      onTap: _tapKill,
                      minHeight: 48,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: Text(
                          '斩词',
                          style: text.labelLarge?.copyWith(color: p.textPrimary),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
        const SizedBox(height: 12),
        _SecondaryActionPill(
          key: const ValueKey('switch-to-recall-btn'),
          icon: Icons.style_outlined,
          label: '切回主动回忆',
          palette: p,
          onTap: (_busy || _progress.resolved)
              ? null
              : () => _switchMode(StudyMode.recall),
        ),
      ],
    );
  }

  /// 单列全宽舒展选项列表（解决 320px 下 2×2 仅 75px 释义窄栏问题）。
  Widget _optionGrid(StudyCard card) {
    final n = card.options.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < n; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _optionTile(i, card.options[i], card),
        ],
      ],
    );
  }

  String _badgeLabel(StudyCard card) {
    return card.isNew ? '新词' : (card.isRetest ? '今日重测' : '复习');
  }

  Widget _optionTile(int i, String label, StudyCard card) {
    final state = _progress.stateOf(i);
    return _SpringIn(
      key: ValueKey('opt-${card.wordKey}-$i'),
      animate: _entrance,
      delayMs: 50 + i * 35,
      child: _GlassOption(
        index: i,
        label: label,
        state: state,
        onTap: state == OptionState.neutral ? () => _tap(i) : null,
      ),
    );
  }

  Widget _brokenCard(AppPalette p) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '这个词没有可用释义，跳过。',
          style: text.bodyMedium?.copyWith(color: p.textSecondary),
        ),
        const SizedBox(height: 16),
        GlassSurface(
          onTap: _next,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Text('跳过', style: text.labelLarge),
        ),
      ],
    );
  }

  Widget _summary() {
    final text = Theme.of(context).textTheme;
    final total = _firstRight + _firstWrong;
    final rate = total == 0 ? 0 : (_firstRight * 100 / total).round();

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('这一轮结束了', style: text.headlineSmall),
            const SizedBox(height: 18),
            Center(
              child: ScoreRevealRing(
                percent: rate,
                label: total == 0 ? '本轮完成' : '本轮通过率',
                size: 196,
              ),
            ),
            const SizedBox(height: 20),
            _summaryRow('新词', '$_newDone'),
            _summaryRow('复习', '$_reviewDone'),
            _summaryRow('记忆良好', '$_firstRight'),
            _summaryRow('忘记重测', '$_firstWrong'),
            _summaryRow('通过率', '$rate%'),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _close,
                child: const Text('完成'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryRow(String label, String value) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Text(label,
              style: text.bodyMedium?.copyWith(color: p.textSecondary)),
          const Spacer(),
          Text(value, style: AppTheme.numeric(text.titleMedium)),
        ],
      ),
    );
  }
}

class _RecallCardTransition extends StatefulWidget {
  const _RecallCardTransition({
    required this.exitingRating,
    required this.enterFromUndo,
    required this.cardKey,
    required this.child,
  });

  final RecallRating? exitingRating;
  final bool enterFromUndo;
  final String cardKey;
  final Widget child;

  @override
  State<_RecallCardTransition> createState() => _RecallCardTransitionState();
}

class _RecallCardTransitionState extends State<_RecallCardTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );
  RecallRating? _activeExit;
  bool _isUndoEnter = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.enterFromUndo && !_isUndoEnter && widget.exitingRating == null) {
      _startUndo();
    }
  }

  @override
  void didUpdateWidget(covariant _RecallCardTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.exitingRating != null &&
        widget.exitingRating != oldWidget.exitingRating) {
      _activeExit = widget.exitingRating;
      _isUndoEnter = false;
      _c.duration = Duration(
        milliseconds: switch (_activeExit!) {
          RecallRating.again => 320,
          RecallRating.hard => 310,
          RecallRating.good => 290,
          RecallRating.easy => 270,
        },
      );
      if (MediaQuery.disableAnimationsOf(context)) {
        _c.value = 1;
      } else {
        _c.forward(from: 0);
      }
    } else if (oldWidget.cardKey != widget.cardKey) {
      _activeExit = null;
      if (widget.enterFromUndo) {
        _startUndo();
      } else {
        _isUndoEnter = false;
        _c.value = 0;
      }
    }
  }

  void _startUndo() {
    _isUndoEnter = true;
    _activeExit = null;
    _c.duration = const Duration(milliseconds: 280);
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value;
        if (_activeExit != null) {
          return switch (_activeExit!) {
            RecallRating.again => () {
                final wobble =
                    t < 0.36 ? math.sin(t / 0.36 * math.pi * 2) * 6.5 : 0.0;
                final drop = ((t - 0.16) / 0.84).clamp(0.0, 1.0);
                final e = Curves.easeIn.transform(drop);
                return Opacity(
                  opacity: (1 - e * 0.96).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(wobble - 22 * e, 26 * e),
                    child: Transform.rotate(
                      angle: -0.052 * e,
                      child: Transform.scale(scale: 1 - 0.07 * e, child: child),
                    ),
                  ),
                );
              }(),
            RecallRating.hard => () {
                final nod = t < 0.25 ? math.sin(t / 0.25 * math.pi) : 0.0;
                final slide = Curves.easeInOutCubic.transform(
                  ((t - 0.14) / 0.86).clamp(0.0, 1.0),
                );
                return Opacity(
                  opacity: (1 - slide * 0.96).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(-34 * slide, 4 * nod),
                    child: Transform.rotate(
                      angle: -0.028 * slide,
                      child: Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.diagonal3Values(
                          1 + 0.01 * nod - 0.04 * slide,
                          1 - 0.025 * nod - 0.04 * slide,
                          1,
                        ),
                        child: child,
                      ),
                    ),
                  ),
                );
              }(),
            RecallRating.good => () {
                final e = Curves.easeInCubic.transform(t);
                return Opacity(
                  opacity: (1 - e * 0.96).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(42 * e, -14 * e),
                    child: Transform.rotate(
                      angle: 0.052 * e,
                      child: Transform.scale(scale: 1 - 0.04 * e, child: child),
                    ),
                  ),
                );
              }(),
            RecallRating.easy => () {
                final e = Curves.easeInQuad.transform(t);
                return Opacity(
                  opacity: (1 - e * 0.96).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(68 * e, -22 * e),
                    child: Transform.rotate(
                      angle: 0.08 * e,
                      child: Transform.scale(scale: 1 - 0.06 * e, child: child),
                    ),
                  ),
                );
              }(),
          };
        }
        if (_isUndoEnter) {
          final e = Curves.easeOutBack.transform(t).clamp(0.0, 1.15);
          return Opacity(
            opacity: t.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(-24 * (1 - e), -6 * (1 - e)),
              child: Transform.rotate(
                angle: -0.03 * (1 - e),
                child: Transform.scale(
                  scale: (0.96 + 0.04 * e).clamp(0.9, 1.05),
                  child: child,
                ),
              ),
            ),
          );
        }
        return child!;
      },
    );
  }
}

class _StaggerRateItem extends StatefulWidget {
  const _StaggerRateItem({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_StaggerRateItem> createState() => _StaggerRateItemState();
}

class _StaggerRateItemState extends State<_StaggerRateItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  Timer? _delay;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
      return;
    }
    final ms = widget.index * 35;
    if (ms == 0) {
      _c.forward(from: 0);
    } else {
      _delay = Timer(Duration(milliseconds: ms), () {
        if (mounted) _c.forward(from: 0);
      });
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_c.value);
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, 10 * (1 - t)),
            child: Transform.scale(scale: 0.96 + 0.04 * t, child: child),
          ),
        );
      },
    );
  }
}

class _CardFeedbackPill extends StatelessWidget {
  const _CardFeedbackPill({
    required this.label,
    required this.rating,
    required this.palette,
    super.key,
  });

  final String label;
  final RecallRating rating;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final (bg, bd, fg) = switch (rating) {
      RecallRating.again => (
          palette.rateAgainBg,
          palette.rateAgainBorder,
          palette.wrongPink,
        ),
      RecallRating.hard => (
          palette.rateHardBg,
          palette.rateHardBorder,
          palette.ringOrange,
        ),
      RecallRating.good => (
          palette.rateGoodBg,
          palette.rateGoodBorder,
          palette.accentBlue,
        ),
      RecallRating.easy => (
          palette.rateEasyBg,
          palette.rateEasyBorder,
          palette.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14633F),
        ),
    };
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: Transform.scale(scale: 0.92 + 0.08 * t, child: child),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: Color.alphaBlend(bg, palette.surface),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: bd, width: 1),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
        ),
      ),
    );
  }
}

class _UndoCapsule extends StatelessWidget {
  const _UndoCapsule({
    required this.label,
    required this.onUndo,
    super.key,
  });

  final String label;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - t)),
          child: child,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        decoration: BoxDecoration(
          color: p.textPrimary,
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [
            BoxShadow(
              color: Color(0x26000000),
              blurRadius: 16,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: text.labelSmall?.copyWith(
                color: p.background,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
            const SizedBox(width: 10),
            InkWell(
              key: const ValueKey('recall-undo-btn'),
              onTap: onUndo,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: p.background.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '撤回',
                  style: text.labelSmall?.copyWith(
                    color: p.background,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RateButton extends StatefulWidget {
  const _RateButton({
    required this.rating,
    required this.intervalLabel,
    required this.palette,
    required this.onTap,
    this.fxTick = 0,
  });

  final RecallRating rating;
  final String intervalLabel;
  final AppPalette palette;
  final VoidCallback? onTap;
  final int fxTick;

  @override
  State<_RateButton> createState() => _RateButtonState();
}

class _RateButtonState extends State<_RateButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  @override
  void didUpdateWidget(covariant _RateButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fxTick != oldWidget.fxTick && widget.fxTick > 0) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _c.value = 1;
      } else {
        _c.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final (bg, border, iconColor) = switch (widget.rating) {
      RecallRating.again => (p.rateAgainBg, p.rateAgainBorder, p.wrongPink),
      RecallRating.hard => (p.rateHardBg, p.rateHardBorder, p.ringOrange),
      RecallRating.good => (p.rateGoodBg, p.rateGoodBorder, p.accentBlue),
      RecallRating.easy => (
          p.rateEasyBg,
          p.rateEasyBorder,
          p.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14633F),
        ),
    };
    final disable = MediaQuery.disableAnimationsOf(context);

    return PressScale(
      enabled: widget.onTap != null,
      child: Semantics(
        button: true,
        label: '${widget.rating.label} ${widget.intervalLabel}',
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            final active = _c.isAnimating && !disable;
            final dx = active && widget.rating == RecallRating.again
                ? math.sin(t * math.pi * 4) * 4 * (1 - t)
                : 0.0;
            final scale = !active
                ? 1.0
                : switch (widget.rating) {
                    RecallRating.again => 1.0 - 0.03 * math.sin(t * math.pi),
                    RecallRating.hard =>
                      t < 0.45 ? 0.94 + 0.075 * (t / 0.45) : 1.015 - 0.015 * ((t - 0.45) / 0.55),
                    RecallRating.good =>
                      t < 0.5 ? 0.93 + 0.105 * (t / 0.5) : 1.035 - 0.035 * ((t - 0.5) / 0.5),
                    RecallRating.easy =>
                      t < 0.48 ? 0.91 + 0.14 * (t / 0.48) : 1.05 - 0.05 * ((t - 0.48) / 0.52),
                  };

            final iconWidget = switch (widget.rating) {
              RecallRating.again => Transform.rotate(
                  angle: active ? -t * math.pi * 2 : 0,
                  child: Icon(Icons.replay_rounded, size: 15, color: iconColor),
                ),
              RecallRating.hard => Transform.translate(
                  offset: Offset(
                    0,
                    active ? -math.sin(t * math.pi * 2) * 1.8 : 0,
                  ),
                  child: RatingWaveIcon(color: iconColor, size: 15),
                ),
              RecallRating.good => AnimatedCheckIcon(
                  progress: active ? Curves.easeOut.transform(t) : 1.0,
                  color: iconColor,
                  size: 15,
                ),
              RecallRating.easy => Transform.scale(
                  scale: active ? 1 + 0.24 * math.sin(t * math.pi) : 1.0,
                  child: Icon(Icons.bolt_rounded, size: 16, color: iconColor),
                ),
            };

            return Transform.translate(
              offset: Offset(dx, 0),
              child: Transform.scale(
                scale: scale,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    children: [
                      Material(
                        color: bg,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          key: ValueKey('rate-${widget.rating.name}'),
                          onTap: widget.onTap,
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 54),
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 10,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: active
                                    ? iconColor.withValues(alpha: 0.72)
                                    : border,
                                width: active ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    iconWidget,
                                    const SizedBox(width: 4),
                                    Text(
                                      widget.rating.label,
                                      maxLines: 1,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: p.textPrimary,
                                          ),
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.textPrimary.withValues(alpha: 0.06),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        widget.intervalLabel,
                                        maxLines: 1,
                                        style: AppTheme.numeric(
                                          Theme.of(context).textTheme.labelSmall,
                                        ).copyWith(
                                          color: p.textSecondary,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (active && widget.rating == RecallRating.easy)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: FractionalTranslation(
                              translation: Offset(-1.2 + 2.4 * t, 0),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Colors.transparent,
                                      Colors.white.withValues(
                                        alpha: p.isDark ? 0.24 : 0.42,
                                      ),
                                      Colors.transparent,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 单词卡（保持公开结构以兼容既有测试 `liquid_glass_test.dart`）。
class StudyWordCard extends StatelessWidget {
  const StudyWordCard({
    required this.card,
    this.onSpeak,
    this.onLookup,
    super.key,
  });

  final StudyCard card;
  final VoidCallback? onSpeak;
  final VoidCallback? onLookup;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: GlassSurface(
            radius: LiquidGlass.bevel,
            padding: const EdgeInsets.all(20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(card.word, style: text.displaySmall),
                      if (card.phonetic.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text('/${card.phonetic}/', style: text.bodyLarge),
                      ],
                    ],
                  ),
                ),
                if (onLookup != null)
                  IconButton(
                    key: const ValueKey('card-lookup'),
                    onPressed: onLookup,
                    tooltip: '查词',
                    iconSize: 18,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    icon: Icon(
                      Icons.search_rounded,
                      color: p.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        GlassSurface(
          onTap: onSpeak,
          radius: LiquidGlass.bevel,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.volume_up_rounded, size: 16, color: p.textPrimary),
              const SizedBox(width: 6),
              Text(
                '发音',
                style: text.labelLarge?.copyWith(color: p.textPrimary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class StudyTopCapsule extends StatelessWidget {
  const StudyTopCapsule({
    required this.label,
    required this.onClose,
    this.onDetail,
    this.center,
    super.key,
  });

  final String label;
  final VoidCallback onClose;
  final VoidCallback? onDetail;
  final Widget? center;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: p.textPrimary,
        );

    return GlassSurface(
      radius: 999,
      blur: 0,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          _CapsuleButton(
            icon: Icons.close_rounded,
            tooltip: '退出学习',
            onTap: onClose,
          ),
          Expanded(
            child: Center(child: center ?? Text(label, style: style)),
          ),
          if (onDetail != null)
            _CapsuleButton(
              icon: Icons.menu_book_outlined,
              tooltip: '词条详情',
              onTap: onDetail!,
            )
          else
            const SizedBox(width: 40),
        ],
      ),
    );
  }
}

class _CapsuleButton extends StatelessWidget {
  const _CapsuleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, size: 20),
      color: p.textPrimary,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
    );
  }
}

class StudyProgressLine extends StatefulWidget {
  const StudyProgressLine({
    required this.value,
    this.thickness = 2,
    this.pulseTick = 0,
    this.easySheen = false,
    super.key,
  });

  final double value;
  final double thickness;
  final int pulseTick;
  final bool easySheen;

  @override
  State<StudyProgressLine> createState() => _StudyProgressLineState();
}

class _StudyProgressLineState extends State<StudyProgressLine>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 440),
  );

  @override
  void didUpdateWidget(covariant StudyProgressLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulseTick != oldWidget.pulseTick && widget.pulseTick > 0) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _pulse.value = 1;
      } else {
        _pulse.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final track = Theme.of(context).progressIndicatorTheme.linearTrackColor ??
        p.divider;
    final clamped = widget.value.clamp(0.0, 1.0);
    final disable = MediaQuery.disableAnimationsOf(context);

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.thickness / 2),
      child: SizedBox(
        height: widget.thickness,
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: ColoredBox(color: track)),
              Positioned.fill(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: clamped,
                    heightFactor: 1,
                    child: ColoredBox(color: p.ringOrange),
                  ),
                ),
              ),
              if (!disable)
                AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, _) {
                    if (!_pulse.isAnimating || clamped <= 0) {
                      return const SizedBox.shrink();
                    }
                    final t = _pulse.value;
                    final endX = constraints.maxWidth * clamped;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        if (widget.easySheen)
                          Positioned(
                            left: (endX * t) - 24,
                            top: 0,
                            bottom: 0,
                            width: 48,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    Colors.transparent,
                                    Colors.white.withValues(alpha: 0.8),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          left: endX - 4,
                          top: (widget.thickness / 2) - 4,
                          child: Opacity(
                            opacity: (1 - t) * 0.9,
                            child: Transform.scale(
                              scale: 0.6 + 1.4 * t,
                              child: Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: p.ringOrange,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class StudyTagPill extends StatelessWidget {
  const StudyTagPill({
    required this.label,
    this.emphasized = false,
    super.key,
  });

  final String label;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final style = emphasized
        ? text.labelMedium?.copyWith(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          )
        : text.labelSmall?.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w400,
            color: p.textTertiary,
          );

    return GlassSurface(
      radius: 999,
      blur: 0,
      padding: EdgeInsets.symmetric(
        horizontal: emphasized ? 12 : 9,
        vertical: emphasized ? 6 : 4,
      ),
      child: Text(label, style: style),
    );
  }
}

class _SpringIn extends StatefulWidget {
  const _SpringIn({
    required this.child,
    this.delayMs = 0,
    this.animate = true,
    super.key,
  });

  final Widget child;
  final int delayMs;
  final bool animate;

  @override
  State<_SpringIn> createState() => _SpringInState();
}

class _SpringInState extends State<_SpringIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    if (!widget.animate) {
      _c.value = 1;
      return;
    }
    if (widget.delayMs <= 0) {
      _start();
    } else {
      _delay = Timer(Duration(milliseconds: widget.delayMs), _start);
    }
  }

  @override
  void didUpdateWidget(covariant _SpringIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate && _c.value != 1) {
      _delay?.cancel();
      _delay = null;
      _c.value = 1;
    }
  }

  void _start() {
    if (!mounted) return;
    _c.animateWith(SpringSimulation(LiquidGlass.spring, 0, 1, 0));
  }

  @override
  void dispose() {
    _delay?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (!widget.animate || disableAnim) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value.clamp(0.0, 1.0);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 14 * (1 - t)),
            child: Transform.scale(scale: 0.96 + 0.04 * t, child: child),
          ),
        );
      },
    );
  }
}

class _GlassOption extends StatefulWidget {
  const _GlassOption({
    required this.index,
    required this.label,
    required this.state,
    required this.onTap,
  });

  final int index;
  final String label;
  final OptionState state;
  final VoidCallback? onTap;

  @override
  State<_GlassOption> createState() => _GlassOptionState();
}

class _GlassOptionState extends State<_GlassOption>
    with TickerProviderStateMixin {
  late final AnimationController _press = AnimationController(vsync: this);
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  late final AnimationController _resolve = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );

  Offset _focal = Offset.zero;
  Size _size = Size.zero;
  bool _wrongVisible = false;
  bool _didSyncInit = false;

  @override
  void initState() {
    super.initState();
    _shake.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _wrongVisible = true);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didSyncInit) {
      _didSyncInit = true;
      _sync(widget.state);
    }
  }

  @override
  void didUpdateWidget(covariant _GlassOption old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) _sync(widget.state);
  }

  void _sync(OptionState now) {
    final disable = mounted && MediaQuery.disableAnimationsOf(context);
    switch (now) {
      case OptionState.wrong:
        if (disable) {
          _wrongVisible = true;
          _shake.value = 1;
        } else {
          _wrongVisible = false;
          _shake.forward(from: 0);
        }
      case OptionState.correct:
        if (disable) {
          _resolve.value = 1;
        } else {
          _resolve.forward(from: 0);
        }
      case OptionState.neutral:
        _wrongVisible = false;
        _press.value = 0;
        _glow.value = 0;
        _shake.value = 0;
        _resolve.value = 0;
      case OptionState.dimmed:
        break;
    }
  }

  @override
  void dispose() {
    _press.dispose();
    _glow.dispose();
    _shake.dispose();
    _resolve.dispose();
    super.dispose();
  }

  void _down(TapDownDetails d) {
    if (widget.onTap == null) return;
    _size = context.size ?? Size.zero;
    setState(() => _focal = d.localPosition);
    _press.animateTo(1, duration: const Duration(milliseconds: 90), curve: Curves.easeOut);
    _glow.animateTo(1, duration: const Duration(milliseconds: 90), curve: Curves.easeOut);
  }

  void _release() {
    if (widget.onTap == null) return;
    _press.animateWith(SpringSimulation(LiquidGlass.spring, _press.value, 0, 0));
    _glow.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return AnimatedBuilder(
      animation: Listenable.merge([_press, _glow, _shake, _resolve]),
      builder: (context, _) {
        final press = _press.value.clamp(0.0, 1.0);
        final glow = _glow.value.clamp(0.0, 1.0);
        final resolve = _resolve.value.clamp(0.0, 1.0);
        final shake = _shake.value.clamp(0.0, 1.0);
        final showWrong = widget.state == OptionState.wrong && _wrongVisible;
        final state = widget.state;

        var tintColor = p.glassBase;
        var tintAlpha = p.glassTintAlpha;
        var highlight = 1.0;
        var shadow = LiquidGlass.shadow;
        var fg = p.textPrimary;
        var letterFg = p.textSecondary;

        if (state == OptionState.correct) {
          tintAlpha = p.glassSelectedAlpha;
          highlight = 1.6;
          shadow = LiquidGlass.shadowSelected;
        } else if (showWrong) {
          tintColor = p.wrongPink;
          tintAlpha = 0.22;
          highlight = 1.2;
        } else if (state == OptionState.dimmed) {
          tintAlpha = 0.03;
          fg = p.textDisabled;
          letterFg = p.textDisabled;
        }

        final shakeX = math.sin(shake * math.pi * 7) * 6 * (1 - shake);
        final tilt = Matrix4.identity();
        if (press > 0 && _size.width > 0 && _size.height > 0) {
          final dx = (_focal.dx / _size.width - 0.5) * 2;
          final dy = (_focal.dy / _size.height - 0.5) * 2;
          tilt.setEntry(3, 2, 0.0015);
          tilt.rotateX(dy * 0.035 * press);
          tilt.rotateY(-dx * 0.035 * press);
        }
        final scale =
            (1 - (1 - LiquidGlass.pressScale) * press) * (1 + 0.03 * resolve);

        return Semantics(
          button: true,
          enabled: widget.onTap != null,
          label: widget.label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.onTap == null ? null : _down,
            onTapUp: widget.onTap == null ? null : (_) => _release(),
            onTapCancel: widget.onTap == null ? null : _release,
            onTap: widget.onTap,
            child: Transform.translate(
              offset: Offset(shakeX, 0),
              child: Transform.scale(
                scale: scale,
                child: Transform(
                  transform: tilt,
                  alignment: Alignment.center,
                  child: GlassSurface(
                    // 单列四选一设 blur: 0 避免 8 层 BackdropFilter 在低端机掉帧
                    blur: 0,
                    minHeight: 58,
                    radius: LiquidGlass.bevel,
                    tintColor: tintColor,
                    tintAlpha: tintAlpha,
                    highlight: highlight,
                    shadow: shadow,
                    overlay: glow > 0.01
                        ? _TouchGlow(focal: _focal, opacity: glow)
                        : null,
                    child: Row(
                      children: [
                        Container(
                          width: 26,
                          height: 26,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: p.surfaceMuted,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            String.fromCharCode(65 + widget.index),
                            style: text.labelSmall?.copyWith(
                              color: letterFg,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            widget.label,
                            style: text.titleMedium?.copyWith(color: fg),
                          ),
                        ),
                        if (state == OptionState.correct)
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: CustomPaint(
                              painter: _CheckPainter(resolve, fg),
                            ),
                          )
                        else if (showWrong)
                          Icon(Icons.close_rounded, color: fg, size: 20),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TouchGlow extends StatelessWidget {
  const _TouchGlow({required this.focal, required this.opacity});

  final Offset focal;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (w <= 0 || h <= 0) return const SizedBox.shrink();
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(
                (focal.dx / w) * 2 - 1,
                (focal.dy / h) * 2 - 1,
              ),
              radius: 0.65,
              colors: <Color>[
                Colors.white.withValues(alpha: 0.20 * opacity),
                Colors.white.withValues(alpha: 0),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter(this.progress, this.color);

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.15, h * 0.55)
      ..lineTo(w * 0.42, h * 0.80)
      ..lineTo(w * 0.88, h * 0.25);
    final metric = path.computeMetrics().first;
    final drawn = metric.extractPath(
      0,
      metric.length * progress.clamp(0.0, 1.0),
    );
    canvas.drawPath(
      drawn,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) =>
      old.progress != progress || old.color != color;
}

class _SecondaryActionPill extends StatelessWidget {
  const _SecondaryActionPill({
    required this.icon,
    required this.label,
    required this.palette,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final AppPalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = onTap != null;
    final fg = enabled ? palette.textPrimary : palette.textDisabled;
    final iconColor = enabled ? palette.textSecondary : palette.textDisabled;
    const radius = BorderRadius.all(Radius.circular(14));

    return Material(
      color: palette.surface.withValues(alpha: palette.isDark ? 0.92 : 0.90),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: palette.divider, width: 0.8),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: iconColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
