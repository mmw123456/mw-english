import 'dart:convert';
import 'dart:math' as math;

import 'package:fsrs/fsrs.dart' as fsrs;

import '../../app/app_defaults.dart';

/// 四档主动回忆自评（对应 FSRS-6 `Rating` 1–4）。
enum RecallRating {
  again(1, '忘记', fsrs.Rating.again),
  hard(2, '模糊', fsrs.Rating.hard),
  good(3, '认识', fsrs.Rating.good),
  easy(4, '熟知', fsrs.Rating.easy);

  const RecallRating(this.value, this.label, this.fsrsRating);

  final int value;
  final String label;
  final fsrs.Rating fsrsRating;

  static RecallRating fromValue(int v) {
    return RecallRating.values.firstWhere(
      (r) => r.value == v,
      orElse: () => RecallRating.good,
    );
  }
}

/// 逾期阻尼评估结果。
class OverdueDamping {
  const OverdueDamping({
    required this.effectiveNowUtc,
    required this.damped,
    required this.overdueDays,
  });

  /// 传入 FSRS 的有效评估时刻（强 UTC）。
  final DateTime effectiveNowUtc;

  /// 是否触发了 >7 天逾期阻尼。
  final bool damped;

  /// 真实逾期天数（向下取整，未逾期为 0）。
  final int overdueDays;
}

/// 一次 FSRS 复习后的完整产出。
class FsrsOutcome {
  const FsrsOutcome({
    required this.card,
    required this.interval,
    required this.mappedBox,
    required this.damped,
    required this.overdueDays,
    required this.retest,
  });

  final fsrs.Card card;
  final Duration interval;

  /// 映射回七档展示色点 / 兼容 `study_record.box`（0–6）。
  final int mappedBox;

  final bool damped;
  final int overdueDays;

  /// 当日仍需重测（忘记 / 处于 learning 或 relearning 步内）。
  final bool retest;
}

/// FSRS-6 调度封装（基于 `fsrs: ^2.0.1`，MIT 协议）。
///
/// 硬约束：
/// - 所有 `DateTime` 强转 UTC（`fsrs` 2.0.1 遇非 UTC 直接抛 ArgumentError）；
/// - `leitner_box` 只读迁移：`box 1–6 → stability = [1, 2, 4, 7, 15, 30]` 天；
/// - 逾期阻尼：超期 > 7 天按 7 天重排间隔，并将新 `due` / `lastReview` 锚定回真实 `nowUtc`；
/// - 默认关闭 fuzzing，让 4 档按钮预览间隔与实际落库间隔 100% 一致。
class FsrsScheduler {
  FsrsScheduler({
    double desiredRetention = 0.9,
    bool enableFuzzing = false,
  }) : _scheduler = fsrs.Scheduler(
          desiredRetention: desiredRetention,
          enableFuzzing: enableFuzzing,
        );

  final fsrs.Scheduler _scheduler;

  /// `leitner_box` 1–6 到初始稳定度（天）的固定映射表。
  static const List<double> legacyBoxStability = <double>[
    0.0,
    1.0,
    2.0,
    4.0,
    7.0,
    15.0,
    30.0,
  ];

  /// 强转 UTC。
  static DateTime ensureUtc(DateTime dt) => dt.isUtc ? dt : dt.toUtc();

  /// 从词条键稳定派生 cardId（非负 31 位整数，避免重复建卡碰号）。
  static int cardIdFor(String wordKey) {
    final k = wordKey.trim().toLowerCase();
    var hash = 0x811c9dc5;
    for (final code in k.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  /// 创建全新 learning 卡片（UTC）。
  static fsrs.Card newCard(String wordKey, {DateTime? now}) {
    final utc = ensureUtc(now ?? DateTime.now());
    return fsrs.Card(
      cardId: cardIdFor(wordKey),
      state: fsrs.State.learning,
      step: 0,
      due: utc,
    );
  }

  /// 熟词快筛「标已掌握」：直接给稳定高间隔（stability=30d, box=6, due=+30d UTC）。
  static fsrs.Card masteredCard(String wordKey, {DateTime? now}) {
    final utc = ensureUtc(now ?? DateTime.now());
    return fsrs.Card(
      cardId: cardIdFor(wordKey),
      state: fsrs.State.review,
      step: null,
      stability: 30.0,
      difficulty: 3.5,
      due: utc.add(const Duration(days: 30)),
      lastReview: utc,
    );
  }

  /// 只读迁移：`leitner_box` 1–6 → FSRS 卡片状态。
  ///
  /// 原始 `box` 永远保存在调用方的 `legacy_box` 只读列里，本函数只产新卡片。
  static fsrs.Card migrateFromLeitnerBox({
    required String wordKey,
    required int box,
    int? dueAtMs,
    int? lastSeenAtMs,
    DateTime? now,
  }) {
    final utc = ensureUtc(now ?? DateTime.now());
    if (box <= 0) {
      return newCard(wordKey, now: utc);
    }
    final clamped = box.clamp(1, 6);
    final stability = legacyBoxStability[clamped];
    final dueUtc = (dueAtMs != null && dueAtMs > 0)
        ? DateTime.fromMillisecondsSinceEpoch(dueAtMs, isUtc: true)
        : utc;
    final lastUtc = (lastSeenAtMs != null && lastSeenAtMs > 0)
        ? DateTime.fromMillisecondsSinceEpoch(lastSeenAtMs, isUtc: true)
        : utc.subtract(Duration(days: clamped));

    return fsrs.Card(
      cardId: cardIdFor(wordKey),
      state: fsrs.State.review,
      step: null,
      stability: stability,
      difficulty: 5.0,
      due: dueUtc,
      lastReview: lastUtc,
    );
  }

  /// 序列化 `Card.toMap()` 为 JSON（强 UTC ISO-8601）。
  static String encodeCard(fsrs.Card card) {
    final normalized = card.copyWith(
      due: ensureUtc(card.due),
      lastReview: card.lastReview == null ? null : ensureUtc(card.lastReview!),
    );
    return jsonEncode(normalized.toMap());
  }

  /// 安全反序列化 `Card.toMap()` JSON（兼容 JSON 数字为 `int` 或 `double` + 强 UTC）。
  static fsrs.Card? decodeCard(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return null;
      return cardFromMap(map);
    } catch (_) {
      return null;
    }
  }

  /// 安全的 Map → Card（修复 `fsrs` 2.0.1 原生 `as double?` 遇 int 崩溃 + 损坏字段兜底）。
  static fsrs.Card cardFromMap(Map<String, dynamic> map) {
    final rawDue = map['due'] as String?;
    final rawLast = map['lastReview'] as String?;
    final state = fsrs.State.fromValue((map['state'] as num).toInt());
    final rawStab = (map['stability'] as num?)?.toDouble();
    final rawDiff = (map['difficulty'] as num?)?.toDouble();
    final stability = (rawStab != null && rawStab.isFinite && rawStab > 0)
        ? rawStab
        : (state == fsrs.State.review ? 1.0 : null);
    final difficulty = (rawDiff != null && rawDiff.isFinite && rawDiff >= 1.0 && rawDiff <= 10.0)
        ? rawDiff
        : (state == fsrs.State.review ? 5.0 : null);
    final rawStep = (map['step'] as num?)?.toInt();
    final step = (state == fsrs.State.learning || state == fsrs.State.relearning)
        ? (rawStep ?? 0)
        : rawStep;
    return fsrs.Card(
      cardId: (map['cardId'] as num).toInt(),
      state: state,
      step: step,
      stability: stability,
      difficulty: difficulty,
      due: rawDue == null
          ? DateTime.now().toUtc()
          : ensureUtc(DateTime.parse(rawDue)),
      lastReview:
          rawLast == null ? null : ensureUtc(DateTime.parse(rawLast)),
    );
  }

  /// 稳定度（天）映射到七档色点 / 兼容 `box`（0–6）。
  static int stabilityToBox(double? stability, fsrs.State state) {
    final s = stability ?? 0.0;
    if (s <= 0) return 0;
    if (state == fsrs.State.learning || state == fsrs.State.relearning) {
      return s >= 1.0 ? 1 : 0;
    }
    if (s < 2.0) return 1;
    if (s < 4.0) return 2;
    if (s < 7.0) return 3;
    if (s < 15.0) return 4;
    if (s < 30.0) return 5;
    return 6;
  }

  /// 逾期阻尼：review 状态超期 > 7 天时，按 `due + 7 天` 计算新间隔。
  static OverdueDamping applyOverdueDamping(
    fsrs.Card card,
    DateTime now, {
    int maxOverdueDays = AppDefaults.overdueDampingDays,
  }) {
    final nowUtc = ensureUtc(now);
    final dueUtc = ensureUtc(card.due);
    final maxOverdue = Duration(days: maxOverdueDays);
    if (card.state == fsrs.State.review && nowUtc.isAfter(dueUtc)) {
      final overdue = nowUtc.difference(dueUtc);
      if (overdue > maxOverdue) {
        return OverdueDamping(
          effectiveNowUtc: dueUtc.add(maxOverdue),
          damped: true,
          overdueDays: overdue.inDays,
        );
      }
      return OverdueDamping(
        effectiveNowUtc: nowUtc,
        damped: false,
        overdueDays: overdue.inDays,
      );
    }
    return OverdueDamping(
      effectiveNowUtc: nowUtc,
      damped: false,
      overdueDays: 0,
    );
  }

  /// 执行一次 FSRS-6 复习（自动强 UTC + 逾期阻尼）。
  FsrsOutcome review(
    fsrs.Card card,
    RecallRating rating, {
    DateTime? now,
  }) {
    final nowUtc = ensureUtc(now ?? DateTime.now());
    final normalizedCard = card.copyWith(
      due: ensureUtc(card.due),
      lastReview: card.lastReview == null ? null : ensureUtc(card.lastReview!),
    );
    final damping = applyOverdueDamping(normalizedCard, nowUtc);
    final result = _scheduler.reviewCard(
      normalizedCard,
      rating.fsrsRating,
      reviewDateTime: damping.effectiveNowUtc,
    );

    var updated = result.card;
    final rawInterval = updated.due.toUtc().difference(damping.effectiveNowUtc);
    final safeInterval =
        rawInterval.isNegative ? const Duration(minutes: 1) : rawInterval;

    // 逾期阻尼时把新到期时间和 lastReview 锚定回真正的 nowUtc，避免算到过去。
    if (damping.damped) {
      updated = updated.copyWith(
        due: nowUtc.add(safeInterval),
        lastReview: nowUtc,
      );
    } else {
      updated = updated.copyWith(
        due: ensureUtc(updated.due),
        lastReview:
            updated.lastReview == null ? nowUtc : ensureUtc(updated.lastReview!),
      );
    }

    final retest = rating == RecallRating.again ||
        updated.state != fsrs.State.review;
    final box = stabilityToBox(updated.stability, updated.state);

    return FsrsOutcome(
      card: updated,
      interval: safeInterval,
      mappedBox: box,
      damped: damping.damped,
      overdueDays: damping.overdueDays,
      retest: retest,
    );
  }

  /// 预计算 4 档自评各自的间隔文案（供翻卡底部按钮实时展示）。
  Map<RecallRating, String> previewLabels(
    fsrs.Card card, {
    DateTime? now,
  }) {
    final nowUtc = ensureUtc(now ?? DateTime.now());
    return {
      for (final r in RecallRating.values)
        r: formatInterval(review(card, r, now: nowUtc).interval),
    };
  }

  /// 将间隔格式化为紧凑中文标签（`1分` / `10分` / `18时` / `3天` / `2月` / `1.2年`）。
  static String formatInterval(Duration d) {
    final mins = math.max(1, d.inMinutes);
    if (mins < 60) return '$mins分';
    final hours = d.inHours;
    if (hours < 24) return '$hours时';
    final days = d.inDays;
    if (days < 30) return '$days天';
    if (days < 365) {
      final months = math.min(11, math.max(1, (days / 30).round()));
      return '$months月';
    }
    final years = days / 365;
    return '${years.toStringAsFixed(years >= 10 ? 0 : 1)}年';
  }
}
