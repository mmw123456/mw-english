import 'package:fsrs/fsrs.dart' as fsrs;

import '../study/leitner.dart';

/// 会话里的一张卡（v0.15.0 扩展分层元数据、词本来源与 FSRS 状态）。
class StudyCard {
  const StudyCard({
    required this.wordKey,
    required this.word,
    required this.phonetic,
    required this.meaning,
    required this.meaningEcdict,
    required this.box,
    required this.isNew,
    required this.isRetest,
    required this.options,
    required this.answerIndex,
    this.bookLabel = '',
    this.tier = '',
    this.familyWords = const [],
    this.confusable = '',
    this.fsrsCard,
    this.audioMiss = false,
  });

  final String wordKey;
  final String word;
  final String phonetic;

  /// 核心中文释义（翻卡与四选一正确项共用）。
  final String meaning;

  /// 词典补全释义。
  final String meaningEcdict;

  /// 兼容七档展示色点（0–6）。
  final int box;

  final bool isNew;
  final bool isRetest;

  /// 四选一选项与正确下标（主动回忆模式不展示）。
  final List<String> options;
  final int answerIndex;

  /// 词本短标（如 `雅思核心` / `收藏本` / `Top300`）。
  final String bookLabel;

  /// 分层（`1A` / `1B` / `2` / `3` / 空）。
  final String tier;

  /// 附带同族词（主动回忆正/反面展示）。
  final List<String> familyWords;

  /// 易混词提醒（主动回忆翻面后展示）。
  final String confusable;

  /// FSRS-6 当前卡片状态（强 UTC）。
  final fsrs.Card? fsrsCard;

  /// 是否被纯听音盲测标为「听觉漏词」。
  final bool audioMiss;
}

/// 一次学习会话。
class StudySession {
  const StudySession({
    required this.cards,
    required this.quota,
    required this.newCount,
    required this.reviewCount,
    required this.retestCount,
    required this.learnedToday,
    this.coreCount = 0,
    this.favCount = 0,
  });

  final List<StudyCard> cards;
  final DailyQuota quota;
  final int newCount;
  final int reviewCount;
  final int retestCount;
  final int learnedToday;
  final int coreCount;
  final int favCount;

  bool get isEmpty => cards.isEmpty;
}

/// 一次作答的结果。
class AnswerResult {
  const AnswerResult({
    required this.box,
    required this.dueInDays,
    required this.retest,
    required this.promoted,
    required this.demoted,
    this.intervalLabel = '',
    this.damped = false,
    this.overdueDays = 0,
  });

  final int box;
  final int dueInDays;
  final bool retest;
  final bool promoted;
  final bool demoted;
  final String intervalLabel;
  final bool damped;
  final int overdueDays;
}
