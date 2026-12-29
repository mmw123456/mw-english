import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:fsrs/fsrs.dart' as fsrs;
import 'package:sqflite/sqflite.dart'
    show ConflictAlgorithm, Database, DatabaseExecutor, Sqflite;

import '../../app/app_defaults.dart';
import '../db/app_database.dart';
import '../models/killed_word.dart';
import '../models/study_card.dart';
import '../study/choice_options.dart';
import '../study/fsrs_scheduler.dart';
import '../study/leitner.dart';
import '../study/mastery.dart';
import '../study/study_mode.dart';
import '../study/word_lexicon.dart';
import '../vocab/ielts_tier_bank.dart';
import 'settings_dao.dart';

/// 今日概况。学习页顶部卡片读这个。
class TodayStats {
  const TodayStats({
    required this.newLearned,
    required this.newTarget,
    required this.dueReview,
    required this.wrongToday,
    required this.totalLearned,
    required this.mastered,
    required this.gapDays,
    required this.reduced,
    this.softReminded = false,
    this.meltedDown = false,
    this.studyMinutesToday = 0,
    this.audioMissCount = 0,
  });

  final int newLearned;
  final int newTarget;
  final int dueReview;
  final int wrongToday;
  final int totalLearned;
  final int mastered;
  final int gapDays;
  final bool reduced;
  final bool softReminded;
  final bool meltedDown;
  final int studyMinutesToday;
  final int audioMissCount;

  static const TodayStats empty = TodayStats(
    newLearned: 0,
    newTarget: AppDefaults.defaultCoreQuota + AppDefaults.defaultFavQuota,
    dueReview: 0,
    wrongToday: 0,
    totalLearned: 0,
    mastered: 0,
    gapDays: 0,
    reduced: false,
  );
}

/// 某一天的学习量。
class DayTotal {
  const DayTotal({required this.newWords, required this.reviews});

  final int newWords;
  final int reviews;

  int get total => newWords + reviews;

  static const DayTotal empty = DayTotal(newWords: 0, reviews: 0);
}

/// 学习记录的读写 + 会话装配（v0.15.0：FSRS-6 + 双队列 + 纯听音盲测 + 35 分钟熔断）。
class StudyDao {
  const StudyDao();

  static const ConflictAlgorithm dayStatConflict = ConflictAlgorithm.ignore;
  static final FsrsScheduler _fsrs = FsrsScheduler();

  static ({int from, int to}) todayRange([DateTime? now]) {
    final n = now ?? DateTime.now();
    final from = DateTime(n.year, n.month, n.day);
    final to = DateTime(n.year, n.month, n.day + 1);
    return (
      from: from.millisecondsSinceEpoch,
      to: to.millisecondsSinceEpoch,
    );
  }

  /// 默认学习池 SQL（820 ∪ 自加词 ∪ 雅思核心 Tier 1A）。
  static const String activePoolSql = '''
    SELECT word_key FROM my_words
    UNION
    SELECT word_key FROM user_added_words
    UNION
    SELECT word_key FROM vocab_book_word WHERE book_id = '${AppDatabase.ieltsCoreBookId}' AND tier = '1A'
  ''';

  /// 按 `includeTier1B` 开关动态返回学习池 SQL（首页/统计/已斩统一口径）。
  static String activePoolSqlFor({required bool include1B}) {
    final tierClause = include1B ? "tier IN ('1A', '1B')" : "tier = '1A'";
    return '''
    SELECT word_key FROM my_words
    UNION
    SELECT word_key FROM user_added_words
    UNION
    SELECT word_key FROM vocab_book_word WHERE book_id = '${AppDatabase.ieltsCoreBookId}' AND $tierClause
  ''';
  }

  Future<TodayStats> todayStats() async {
    final db = await AppDatabase.open();
    final range = todayRange();
    final nowUtcMs = FsrsScheduler.ensureUtc(DateTime.now()).millisecondsSinceEpoch;

    final newLearned = Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COUNT(*) FROM study_record '
              'WHERE started = 1 AND first_seen_at >= ? AND first_seen_at < ?',
              [range.from, range.to],
            )) ??
        0;

    final dueReview = Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COUNT(*) FROM study_record '
              'WHERE started = 1 AND killed = 0 AND due_at <= ? '
              'AND (box > 0 OR retest = 1 OR fsrs_state > 0)',
              [nowUtcMs],
            )) ??
        0;

    final wrongToday = Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COUNT(*) FROM study_log '
              'WHERE correct = 0 AND at >= ? AND at < ?',
              [range.from, range.to],
            )) ??
        0;

    final totalLearned = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM study_record WHERE started = 1'),
        ) ??
        0;

    final mastered = Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COUNT(*) FROM study_record WHERE ${Mastery.sqlWhere}',
            )) ??
        0;

    final audioMiss = Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COUNT(*) FROM study_record WHERE audio_miss = 1 AND killed = 0',
            )) ??
        0;

    final secs = await const SettingsDao().dailyStudySeconds();
    final quota = await dailyQuota();

    return TodayStats(
      newLearned: newLearned,
      newTarget: quota.newWords,
      dueReview: dueReview,
      wrongToday: wrongToday,
      totalLearned: totalLearned,
      mastered: mastered,
      gapDays: quota.gapDays,
      reduced: quota.reduced,
      softReminded: quota.softReminded,
      meltedDown: quota.meltedDown,
      studyMinutesToday: secs ~/ 60,
      audioMissCount: audioMiss,
    );
  }

  /// 每个词的当前展示档位（0–6）。
  Future<Map<String, int>> boxByWord() async {
    final db = await AppDatabase.open();
    final rows = await db.query(
      'study_record',
      columns: ['word_key', 'box'],
      where: 'started = 1',
    );
    return {
      for (final r in rows) r['word_key'] as String: r['box'] as int,
    };
  }

  /// 每个档位的词数（0–6 七档，单事务快照保证与池总数/已斩一致）。
  Future<Map<int, int>> boxCounts() async {
    final db = await AppDatabase.open();
    final include1B = await const SettingsDao().includeTier1B();
    final poolSql = activePoolSqlFor(include1B: include1B);
    return db.transaction((txn) async {
      final total = Sqflite.firstIntValue(
            await txn.rawQuery('SELECT COUNT(*) FROM ($poolSql)'),
          ) ??
          0;
      final rows = await txn.rawQuery(
        'SELECT r.box, COUNT(*) AS c FROM ($poolSql) p '
        'JOIN study_record r ON r.word_key = p.word_key '
        'WHERE r.started = 1 AND r.killed = 0 AND r.box > 0 GROUP BY r.box',
      );
      final boxes = <int, int>{
        for (final r in rows) (r['box'] as int): (r['c'] as int?) ?? 0,
      };
      final killed = Sqflite.firstIntValue(await txn.rawQuery(
            'SELECT COUNT(*) FROM ($poolSql) p '
            'JOIN study_record r ON r.word_key = p.word_key '
            'WHERE r.killed = 1',
          )) ??
          0;
      return bandCountsFrom(total: total, boxes: boxes, killed: killed);
    });
  }

  @visibleForTesting
  static Map<int, int> bandCountsFrom({
    required int total,
    required Map<int, int> boxes,
    required int killed,
  }) {
    final counts = <int, int>{for (var b = 0; b <= Leitner.topBox; b++) b: 0};
    var placed = 0;
    boxes.forEach((box, count) {
      if (box <= 0 || count <= 0) return;
      final b = box.clamp(1, Leitner.topBox);
      counts[b] = (counts[b] ?? 0) + count;
      placed += count;
    });
    counts[0] = (total - placed - killed).clamp(0, total);
    return counts;
  }

  Future<int> killedCount() async {
    final db = await AppDatabase.open();
    final include1B = await const SettingsDao().includeTier1B();
    return _killedCount(db, include1B: include1B);
  }

  static Future<int> _killedCount(Database db, {bool include1B = false}) async {
    final poolSql = activePoolSqlFor(include1B: include1B);
    final rows = await db.rawQuery('''
      SELECT COUNT(*) FROM ($poolSql) p
      JOIN study_record r ON r.word_key = p.word_key
      WHERE r.killed = 1
    ''');
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  Future<List<KilledWord>> killedWords() async {
    final db = await AppDatabase.open();
    final include1B = await const SettingsDao().includeTier1B();
    final poolSql = activePoolSqlFor(include1B: include1B);
    final rows = await db.rawQuery('''
      SELECT r.word_key,
             COALESCE(m.word, w.word, u.word_key, r.word_key) AS word,
             COALESCE(NULLIF(m.phonetic, ''), NULLIF(v.phonetic, ''), w.phonetic, '') AS phonetic,
             COALESCE(NULLIF(m.meaning_pdf, ''), NULLIF(v.meaning, ''), NULLIF(u.meaning, ''),
                      w.translation, '') AS meaning,
             CASE WHEN m.word_key IS NULL THEN 0 ELSE 1 END AS in_book,
             CASE WHEN u.word_key IS NULL THEN 0 ELSE 1 END AS added,
             r.box
      FROM ($poolSql) p
      JOIN study_record r ON r.word_key = p.word_key
      LEFT JOIN my_words m ON m.word_key = r.word_key
      LEFT JOIN vocab_book_word v ON v.book_id = ? AND v.word_key = r.word_key
      LEFT JOIN user_added_words u ON u.word_key = r.word_key
      LEFT JOIN words w ON w.word = r.word_key COLLATE NOCASE
      WHERE r.killed = 1
      ORDER BY r.word_key ASC
    ''', [AppDatabase.ieltsCoreBookId]);
    return rows
        .map((r) => KilledWord(
              wordKey: r['word_key'] as String,
              word: (r['word'] as String?) ?? (r['word_key'] as String),
              phonetic: (r['phonetic'] as String?) ?? '',
              meaning: (r['meaning'] as String?) ?? '',
              inWorkbook: ((r['in_book'] as int?) ?? 0) == 1,
              isAdded: ((r['added'] as int?) ?? 0) == 1,
              box: (r['box'] as int?) ?? 0,
            ))
        .toList();
  }

  Future<void> kill(String wordKey) async {
    final db = await AppDatabase.open();
    final key = wordKey.trim().toLowerCase();
    final rows = await db.query(
      'study_record',
      columns: ['word_key'],
      where: 'word_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) {
      final now = FsrsScheduler.ensureUtc(DateTime.now()).millisecondsSinceEpoch;
      await db.insert(
        'study_record',
        {
          'word_key': key,
          'box': 0,
          'due_at': now,
          'first_seen_at': 0,
          'starred': 0,
          'killed': 1,
          'started': 0,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      return;
    }
    await db.update(
      'study_record',
      {'killed': 1},
      where: 'word_key = ?',
      whereArgs: [key],
    );
  }

  Future<void> restore(String wordKey) async {
    final db = await AppDatabase.open();
    await db.update(
      'study_record',
      {'killed': 0},
      where: 'word_key = ?',
      whereArgs: [wordKey.trim().toLowerCase()],
    );
  }

  Future<bool> isKilled(String wordKey) async {
    final db = await AppDatabase.open();
    final rows = await db.query(
      'study_record',
      columns: ['killed'],
      where: 'word_key = ?',
      whereArgs: [wordKey.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    return ((rows.first['killed'] as int?) ?? 0) == 1;
  }

  Future<int> studyDayNumber() async {
    final db = await AppDatabase.open();
    final rows = await db.rawQuery(
      'SELECT MIN(first_seen_at) AS m FROM study_record '
      'WHERE started = 1 AND first_seen_at > 0',
    );
    final first = rows.first['m'] as int?;
    if (first == null) return 0;
    final start = DateTime.fromMillisecondsSinceEpoch(first);
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(start.year, start.month, start.day))
        .inDays;
    return days + 1;
  }

  Future<int> starredCount() async {
    final db = await AppDatabase.open();
    final rows = await db.rawQuery('SELECT COUNT(*) FROM study_record WHERE starred = 1');
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  Future<DateTime?> lastStudyAt() async {
    final db = await AppDatabase.open();
    return _lastStudyAt(db);
  }

  static Future<DateTime?> _lastStudyAt(Database db) async {
    final rows = await db.rawQuery('SELECT MAX(at) AS m FROM study_log');
    final last = rows.first['m'] as int?;
    if (last == null || last <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(last);
  }

  /// 今天的配额（含双队列合计 + **20 分钟温和提醒** + **35 分钟硬熔断保护**）。
  Future<DailyQuota> dailyQuota({DateTime? now}) async {
    final db = await AppDatabase.open();
    final n = now ?? DateTime.now();
    final settings = const SettingsDao();

    // 每次实时检测 20 分钟温和提醒与 35 分钟硬熔断：超额新词配额立刻归零。
    final secs = await settings.dailyStudySeconds(now: n);
    final softReminded = isSessionSoftReminded(
      elapsedSeconds: secs,
      remindMinutes: AppDefaults.sessionSoftRemindMinutes,
      meltdownMinutes: AppDefaults.sessionMeltdownMinutes,
    );
    final melted = isSessionMeltedDown(
      elapsedSeconds: secs,
      limitMinutes: AppDefaults.sessionMeltdownMinutes,
    );

    final key = 'quota_${n.year}-${_two(n.month)}-${_two(n.day)}';
    final rows = await db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );

    DailyQuota? baseQuota;
    if (rows.isNotEmpty) {
      final parts = (rows.first['value'] as String? ?? '').split(',');
      if (parts.length >= 3) {
        final newWords = int.tryParse(parts[0]);
        final cap = int.tryParse(parts[1]);
        final gap = int.tryParse(parts[2]);
        if (newWords != null && cap != null && gap != null) {
          baseQuota = DailyQuota(
            newWords: newWords,
            reviewCap: cap,
            gapDays: gap,
            reduced: parts.length > 3 && parts[3] == '1',
          );
        }
      }
    }

    if (baseQuota == null) {
      final dual = await settings.dualQuota();
      final base = (dual.core + dual.fav)
          .clamp(0, AppDefaults.maxDailyNewWords);
      baseQuota = Leitner.quota(
        lastStudyAt: await _lastStudyAt(db),
        now: n,
        base: base,
      );
      await db.delete(
        'settings',
        where: "key LIKE 'quota_%' AND key <> ?",
        whereArgs: [key],
      );
      await db.insert(
        'settings',
        {
          'key': key,
          'value': '${baseQuota.newWords},${baseQuota.reviewCap},'
              '${baseQuota.gapDays},${baseQuota.reduced ? 1 : 0}',
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    if (melted) {
      return DailyQuota(
        newWords: 0,
        reviewCap: baseQuota.reviewCap,
        gapDays: baseQuota.gapDays,
        reduced: true,
        softReminded: false,
        meltedDown: true,
      );
    }
    if (softReminded) {
      return DailyQuota(
        newWords: baseQuota.newWords,
        reviewCap: baseQuota.reviewCap,
        gapDays: baseQuota.gapDays,
        reduced: baseQuota.reduced,
        softReminded: true,
        meltedDown: false,
      );
    }
    return baseQuota;
  }

  static String _two(int v) => v < 10 ? '0$v' : '$v';

  static String dayKey(DateTime d) =>
      '${d.year}-${_two(d.month)}-${_two(d.day)}';

  Future<Map<String, DayTotal>> dailyTotals({
    required DateTime from,
    required DateTime to,
  }) async {
    final db = await AppDatabase.open();
    final rows = await db.rawQuery(
      'SELECT day, kind, COUNT(*) AS c FROM daily_stat '
      'WHERE day >= ? AND day <= ? GROUP BY day, kind',
      [dayKey(from), dayKey(to)],
    );
    final out = <String, DayTotal>{};
    for (final r in rows) {
      final day = r['day'] as String;
      final count = (r['c'] as int?) ?? 0;
      final prev = out[day] ?? DayTotal.empty;
      out[day] = (r['kind'] as int?) == 0
          ? DayTotal(newWords: prev.newWords + count, reviews: prev.reviews)
          : DayTotal(newWords: prev.newWords, reviews: prev.reviews + count);
    }
    return out;
  }

  Future<int> studyStreak({DateTime? now}) async {
    final db = await AppDatabase.open();
    final rows = await db.rawQuery('SELECT DISTINCT day FROM daily_stat');
    return streakFrom(
      rows.map((r) => r['day'] as String).toSet(),
      now ?? DateTime.now(),
    );
  }

  @visibleForTesting
  static int streakFrom(Set<String> days, DateTime now) {
    if (days.isEmpty) return 0;

    var cursor = DateTime(now.year, now.month, now.day);
    if (!days.contains(dayKey(cursor))) {
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    var streak = 0;
    while (days.contains(dayKey(cursor))) {
      streak++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    return streak;
  }

  /// 装配一次学习会话（双队列：雅思核心 Tier 1A 默认 18 + 收藏本 默认 7）。
  Future<StudySession> buildSession({
    bool onlyReview = false,
    DateTime? now,
  }) async {
    final db = await AppDatabase.open();
    await IeltsTierBank.ensureLoaded();
    final n = now ?? DateTime.now();
    final nowUtc = FsrsScheduler.ensureUtc(n);
    final nowUtcMs = nowUtc.millisecondsSinceEpoch;
    final range = todayRange(n);

    final settings = const SettingsDao();
    final quota = await dailyQuota(now: n);
    final dual = await settings.dualQuota();
    final include1B = await settings.includeTier1B();

    final learnedToday = Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COUNT(*) FROM study_record '
              'WHERE started = 1 AND first_seen_at >= ? AND first_seen_at < ?',
              [range.from, range.to],
            )) ??
        0;

    // 复习队列：覆盖全池（my_words / user_added_words / vocab_book_word）
    final reviewRows = await db.rawQuery(
      '''
      SELECT r.word_key, r.box, r.retest, r.correct_count, r.wrong_count,
             r.due_at, r.last_seen_at, r.fsrs_json, r.audio_miss,
             COALESCE(m.word, w.word, r.word_key) AS word,
             COALESCE(NULLIF(m.phonetic, ''), NULLIF(v.phonetic, ''), w.phonetic, '') AS phonetic,
             COALESCE(NULLIF(m.meaning_pdf, ''), NULLIF(v.meaning, ''), NULLIF(u.meaning, ''), '') AS meaning_pdf,
             COALESCE(m.pdf_truncated, 0) AS pdf_truncated,
             COALESCE(NULLIF(m.meaning_ecdict, ''), NULLIF(v.meaning, ''), NULLIF(u.meaning, ''), w.translation, '') AS meaning_ecdict,
             COALESCE(v.tier, '') AS tier,
             COALESCE(v.batch, '') AS batch,
             COALESCE(v.family_words, '') AS family_words,
             COALESCE(v.confusable, '') AS confusable,
             CASE WHEN v.word_key IS NOT NULL THEN '雅思核心'
                  WHEN u.word_key IS NOT NULL THEN '收藏本'
                  ELSE '词表' END AS book_label
      FROM study_record r
      LEFT JOIN my_words m ON m.word_key = r.word_key
      LEFT JOIN vocab_book_word v ON v.book_id = ? AND v.word_key = r.word_key
      LEFT JOIN user_added_words u ON u.word_key = r.word_key
      LEFT JOIN words w ON w.word = r.word_key COLLATE NOCASE
      WHERE r.started = 1 AND r.killed = 0 AND r.due_at <= ?
        AND (r.box > 0 OR r.retest = 1 OR r.fsrs_state > 0)
        AND (m.word_key IS NOT NULL OR u.word_key IS NOT NULL OR v.word_key IS NOT NULL)
      ORDER BY r.due_at ASC
      LIMIT ?
      ''',
      [AppDatabase.ieltsCoreBookId, nowUtcMs, quota.reviewCap],
    );

    final remainingNew = onlyReview
        ? 0
        : math.max(0, quota.newWords - learnedToday);

    var coreRows = <Map<String, Object?>>[];
    var favRows = <Map<String, Object?>>[];
    if (remainingNew > 0) {
      final tierClause = include1B ? "v.tier IN ('1A', '1B')" : "v.tier = '1A'";
      coreRows = await db.rawQuery(
        '''
        SELECT v.word_key AS word_key,
               COALESCE(m.word, w.word, v.word_key) AS word,
               COALESCE(NULLIF(v.phonetic, ''), NULLIF(m.phonetic, ''), w.phonetic, '') AS phonetic,
               COALESCE(NULLIF(m.meaning_pdf, ''), NULLIF(v.meaning, ''), '') AS meaning_pdf,
               COALESCE(m.pdf_truncated, 0) AS pdf_truncated,
               COALESCE(NULLIF(v.meaning, ''), NULLIF(m.meaning_ecdict, ''), w.translation, '') AS meaning_ecdict,
               v.tier AS tier,
               v.batch AS batch,
               v.family_words AS family_words,
               v.confusable AS confusable,
               '雅思核心' AS book_label,
               0 AS audio_miss
        FROM vocab_book_word v
        LEFT JOIN my_words m ON m.word_key = v.word_key
        LEFT JOIN words w ON w.word = v.word_key COLLATE NOCASE
        LEFT JOIN study_record r ON r.word_key = v.word_key
        WHERE v.book_id = ? AND $tierClause
          AND (r.word_key IS NULL OR r.started = 0)
          AND COALESCE(r.killed, 0) = 0
        ORDER BY CASE WHEN v.tier = '1A' THEN 0 ELSE 1 END,
                 v.tier_order ASC, v.word_key ASC
        LIMIT ?
        ''',
        [AppDatabase.ieltsCoreBookId, remainingNew + 10],
      );

      // 仅在分层表完全为空（精简测试库）时才回落 820 词表，避免 1A 学完拖进 Tier 2/3 冷存档。
      if (coreRows.isEmpty) {
        final hasBook = Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COUNT(*) FROM vocab_book_word WHERE book_id = ?',
              [AppDatabase.ieltsCoreBookId],
            )) ??
            0;
        if (hasBook == 0) {
          coreRows = await db.rawQuery(
            '''
            SELECT m.word_key AS word_key, m.word AS word,
                   m.phonetic AS phonetic, m.meaning_pdf AS meaning_pdf,
                   COALESCE(m.pdf_truncated, 0) AS pdf_truncated,
                   m.meaning_ecdict AS meaning_ecdict,
                   '' AS tier, '' AS batch, '' AS family_words, '' AS confusable,
                   '词表' AS book_label, 0 AS audio_miss
            FROM my_words m
            LEFT JOIN study_record r ON r.word_key = m.word_key
            WHERE (r.word_key IS NULL OR r.started = 0)
              AND COALESCE(r.killed, 0) = 0
            ORDER BY m.no ASC
            LIMIT ?
            ''',
            [remainingNew + 10],
          );
        }
      }

      // 收藏本队列：优先出 Tier 1A 词条，兼容自加/导入短语不丢失
      favRows = await db.rawQuery(
        '''
        SELECT u.word_key AS word_key,
               COALESCE(w.word, u.word_key) AS word,
               COALESCE(NULLIF(v.phonetic, ''), w.phonetic, '') AS phonetic,
               '' AS meaning_pdf,
               COALESCE(NULLIF(u.meaning, ''), NULLIF(v.meaning, ''), w.translation, '') AS meaning_ecdict,
               COALESCE(v.tier, '') AS tier,
               COALESCE(v.batch, '') AS batch,
               COALESCE(v.family_words, '') AS family_words,
               COALESCE(v.confusable, '') AS confusable,
               '收藏本' AS book_label,
               COALESCE(r.audio_miss, 0) AS audio_miss
        FROM user_added_words u
        LEFT JOIN words w ON w.word = u.word_key COLLATE NOCASE
        LEFT JOIN vocab_book_word v ON v.book_id = ? AND v.word_key = u.word_key
        LEFT JOIN study_record r ON r.word_key = u.word_key
        WHERE (r.word_key IS NULL OR r.started = 0)
          AND COALESCE(r.killed, 0) = 0
        ORDER BY CASE WHEN v.tier = '1A' THEN 0 ELSE 1 END, u.added_at ASC
        LIMIT ?
        ''',
        [AppDatabase.ieltsCoreBookId, remainingNew + 60],
      );
    }

    final mixedNew = mixDualQueues<Map<String, Object?>>(
      core: coreRows,
      favorites: favRows,
      coreQuota: dual.core,
      favQuota: dual.fav,
      keyOf: (r) => r['word_key'] as String,
      totalLimit: remainingNew,
    );

    final lex = await WordLexicon.load(db);
    final rng = math.Random();
    final retestCount =
        reviewRows.where((r) => ((r['retest'] as int?) ?? 0) == 1).length;

    final reviews = reviewRows.map((r) {
      return _card(
        row: r,
        box: (r['box'] as int?) ?? 0,
        isNew: false,
        isRetest: ((r['retest'] as int?) ?? 0) == 1,
        lex: lex,
        rng: rng,
        nowUtc: nowUtc,
      );
    }).toList();

    final news = mixedNew.map((r) {
      return _card(
        row: r,
        box: 0,
        isNew: true,
        isRetest: false,
        lex: lex,
        rng: rng,
        nowUtc: nowUtc,
      );
    }).toList();

    final coreCount = news.where((c) => c.bookLabel != '收藏本').length;
    final favCount = news.where((c) => c.bookLabel == '收藏本').length;

    final cards = <StudyCard>[];
    if (quota.reviewsFirst) {
      cards.addAll(reviews);
      cards.addAll(news);
    } else {
      var ri = 0;
      var ni = 0;
      while (ri < reviews.length || ni < news.length) {
        for (var k = 0; k < 4 && ri < reviews.length; k++) {
          cards.add(reviews[ri++]);
        }
        if (ni < news.length) cards.add(news[ni++]);
      }
    }

    return StudySession(
      cards: cards,
      quota: quota,
      newCount: news.length,
      reviewCount: reviews.length,
      retestCount: retestCount,
      learnedToday: learnedToday,
      coreCount: coreCount,
      favCount: favCount,
    );
  }

  /// 纯听音盲测队列：优先「听觉漏词」→ 今日待复习 → 已学词 → Tier 1A。
  Future<List<StudyCard>> loadBlindQueue({
    int limit = 25,
    DateTime? now,
  }) async {
    final db = await AppDatabase.open();
    await IeltsTierBank.ensureLoaded();
    final nowUtc = FsrsScheduler.ensureUtc(now ?? DateTime.now());
    final lex = await WordLexicon.load(db);
    final rng = math.Random();

    final rows = await db.rawQuery(
      '''
      SELECT v.word_key AS word_key,
             COALESCE(m.word, w.word, v.word_key) AS word,
             COALESCE(NULLIF(v.phonetic, ''), NULLIF(m.phonetic, ''), w.phonetic, '') AS phonetic,
             COALESCE(NULLIF(m.meaning_pdf, ''), NULLIF(v.meaning, ''), '') AS meaning_pdf,
             COALESCE(NULLIF(v.meaning, ''), NULLIF(m.meaning_ecdict, ''), w.translation, '') AS meaning_ecdict,
             COALESCE(r.box, 0) AS box,
             COALESCE(r.started, 0) AS started,
             COALESCE(r.retest, 0) AS retest,
             COALESCE(r.due_at, 0) AS due_at,
             COALESCE(r.last_seen_at, 0) AS last_seen_at,
             r.fsrs_json AS fsrs_json,
             COALESCE(r.audio_miss, 0) AS audio_miss,
             v.tier AS tier,
             v.batch AS batch,
             v.family_words AS family_words,
             v.confusable AS confusable,
             '雅思核心' AS book_label
      FROM vocab_book_word v
      LEFT JOIN my_words m ON m.word_key = v.word_key
      LEFT JOIN words w ON w.word = v.word_key
      LEFT JOIN study_record r ON r.word_key = v.word_key
      WHERE v.book_id = ? AND v.tier = '1A' AND COALESCE(r.killed, 0) = 0
      ORDER BY COALESCE(r.audio_miss, 0) DESC,
               COALESCE(r.started, 0) DESC,
               COALESCE(r.due_at, 0) ASC,
               v.tier_order ASC
      LIMIT ?
      ''',
      [AppDatabase.ieltsCoreBookId, limit],
    );

    return rows
        .map(
          (r) => _card(
            row: r,
            box: (r['box'] as int?) ?? 0,
            isNew: ((r['started'] as int?) ?? 0) == 0,
            isRetest: ((r['retest'] as int?) ?? 0) == 1,
            lex: lex,
            rng: rng,
            nowUtc: nowUtc,
          ),
        )
        .toList();
  }

  /// 纯听音盲测作答（单事务：评分调度 + 听觉漏词标记原子落库）。
  Future<AnswerResult> recordBlindResult({
    required StudyCard card,
    required bool heard,
    DateTime? now,
  }) async {
    final db = await AppDatabase.open();
    return db.transaction((txn) async {
      final res = await _answerInTxn(
        txn: txn,
        card: card,
        rating: heard ? RecallRating.good : RecallRating.again,
        questionType: 'blind',
        now: now,
      );
      if (!heard) {
        await txn.rawUpdate(
          'UPDATE study_record SET audio_miss = 1, audio_miss_count = audio_miss_count + 1 '
          'WHERE word_key = ?',
          [card.wordKey],
        );
      } else {
        await txn.update(
          'study_record',
          {'audio_miss': 0},
          where: 'word_key = ?',
          whereArgs: [card.wordKey],
        );
      }
      return res;
    });
  }

  /// 兼容旧四选一接口：映射为 FSRS Good / Again。
  Future<AnswerResult> answer({
    required StudyCard card,
    required bool correct,
    DateTime? now,
  }) =>
      answerWithRating(
        card: card,
        rating: correct ? RecallRating.good : RecallRating.again,
        questionType: 'choice',
        now: now,
      );

  /// FSRS-6 评分落库（强 UTC + 逾期阻尼 + 保留 `legacy_box` 只读快照）。
  Future<AnswerResult> answerWithRating({
    required StudyCard card,
    required RecallRating rating,
    String questionType = 'recall',
    DateTime? now,
  }) async {
    final db = await AppDatabase.open();
    return db.transaction((txn) => _answerInTxn(
          txn: txn,
          card: card,
          rating: rating,
          questionType: questionType,
          now: now,
        ));
  }

  Future<AnswerResult> _answerInTxn({
    required DatabaseExecutor txn,
    required StudyCard card,
    required RecallRating rating,
    required String questionType,
    DateTime? now,
  }) async {
    final n = now ?? DateTime.now();
    final nowUtc = FsrsScheduler.ensureUtc(n);
    final nowMs = nowUtc.millisecondsSinceEpoch;
    final range = todayRange(n);
    final correct = rating != RecallRating.again;
    // 只有 Good / Easy 才计入连对 streak；Hard（模糊）保持不变，防 3 次模糊 10 分钟判「已掌握」。
    final countsForStreak =
        rating == RecallRating.good || rating == RecallRating.easy;

    final rows = await txn.query(
      'study_record',
      where: 'word_key = ?',
      whereArgs: [card.wordKey],
      limit: 1,
    );
    final row = rows.isEmpty ? null : rows.first;
    final started = row != null && ((row['started'] as int?) ?? 0) == 1;
    final prevBox = (row?['box'] as int?) ?? 0;
    final prevStreak = (row?['streak'] as int?) ?? 0;
    final prevPeak = (row?['peak_box'] as int?) ?? 0;
    final prevCc = (row?['correct_count'] as int?) ?? 0;
    final prevWc = (row?['wrong_count'] as int?) ?? 0;
    final prevReps = (row?['fsrs_reps'] as int?) ?? (prevCc + prevWc);
    final prevLapses = (row?['fsrs_lapses'] as int?) ?? prevWc;
    final legacyBox = (row?['legacy_box'] as int?) ?? (started ? prevBox : 0);

    fsrs.Card currentCard;
    final decoded = FsrsScheduler.decodeCard(row?['fsrs_json'] as String?);
    if (decoded != null) {
      currentCard = decoded;
    } else if (started && prevBox > 0) {
      currentCard = FsrsScheduler.migrateFromLeitnerBox(
        wordKey: card.wordKey,
        box: prevBox,
        dueAtMs: row['due_at'] as int?,
        lastSeenAtMs: row['last_seen_at'] as int?,
        now: nowUtc,
      );
    } else {
      currentCard = FsrsScheduler.newCard(card.wordKey, now: nowUtc);
    }

    final outcome = _fsrs.review(currentCard, rating, now: nowUtc);
    final nextBox = outcome.mappedBox;
    final nextStreak = !correct
        ? 0
        : (countsForStreak ? prevStreak + 1 : prevStreak);
    final nextPeak = nextBox > prevPeak ? nextBox : prevPeak;
    final dueAtMs = outcome.card.due.toUtc().millisecondsSinceEpoch;

    final values = <String, Object?>{
      'word_key': card.wordKey,
      'box': nextBox,
      'due_at': dueAtMs,
      'streak': nextStreak,
      'correct_count': prevCc + (correct ? 1 : 0),
      'wrong_count': prevWc + (correct ? 0 : 1),
      'last_seen_at': nowMs,
      'retest': outcome.retest ? 1 : 0,
      'peak_box': nextPeak,
      'started': 1,
      'fsrs_json': FsrsScheduler.encodeCard(outcome.card),
      'fsrs_state': outcome.card.state.value,
      'fsrs_stability': outcome.card.stability ?? 0.0,
      'fsrs_difficulty': outcome.card.difficulty ?? 0.0,
      'fsrs_reps': prevReps + 1,
      'fsrs_lapses': prevLapses + (correct ? 0 : 1),
      'legacy_box': legacyBox,
    };

    if (row == null) {
      values['first_seen_at'] = n.millisecondsSinceEpoch;
      values['starred'] = 0;
      values['killed'] = 0;
      values['audio_miss'] = 0;
      values['audio_miss_count'] = 0;
      await txn.insert('study_record', values);
    } else {
      if (!started) values['first_seen_at'] = n.millisecondsSinceEpoch;
      await txn.update(
        'study_record',
        values,
        where: 'word_key = ?',
        whereArgs: [card.wordKey],
      );
    }

    await txn.insert('study_log', {
      'word_key': card.wordKey,
      'at': n.millisecondsSinceEpoch,
      'correct': correct ? 1 : 0,
      'question_type': questionType,
      'rating': rating.value,
    });

    if (correct) {
      final firstSeen = (row?['first_seen_at'] as int?) ?? n.millisecondsSinceEpoch;
      final isNewToday =
          !started || (firstSeen >= range.from && firstSeen < range.to);
      await txn.insert(
        'daily_stat',
        {
          'day': dayKey(n),
          'word_key': card.wordKey,
          'kind': isNewToday ? 0 : 1,
          'at': n.millisecondsSinceEpoch,
        },
        conflictAlgorithm: dayStatConflict,
      );
    }

    return AnswerResult(
      box: nextBox,
      dueInDays: outcome.interval.inDays,
      retest: outcome.retest,
      promoted: nextBox > prevBox,
      demoted: nextBox < prevBox,
      intervalLabel: FsrsScheduler.formatInterval(outcome.interval),
      damped: outcome.damped,
      overdueDays: outcome.overdueDays,
    );
  }

  StudyCard _card({
    required Map<String, Object?> row,
    required int box,
    required bool isNew,
    required bool isRetest,
    required WordLexicon lex,
    required math.Random rng,
    required DateTime nowUtc,
  }) {
    final key = row['word_key'] as String;
    final word = (row['word'] as String?) ?? key;
    final pdf = ((row['meaning_pdf'] as String?) ?? '').trim();
    final ecdict = ((row['meaning_ecdict'] as String?) ?? '').trim();
    final pdfTrunc = ((row['pdf_truncated'] as int?) ?? 0) == 1;
    final meaning = shortGloss(pdf.isNotEmpty ? pdf : ecdict);
    final richMeaning = buildRichMeaning(
      pdf: pdf,
      ecdict: ecdict,
      pdfTruncated: pdfTrunc,
    );

    final batch = List<String>.of(lex.batchGlosses)..shuffle(rng);
    final choice = ChoiceOptions.build(
      correct: meaning,
      nearMeanings: lex.near(key).map((e) => e.gloss),
      fallbackMeanings: [
        ...lex.sampleInitial(key, rng).map((e) => e.gloss),
        ...batch,
        ...lex.sampleAny(rng).map((e) => e.gloss),
      ],
      rng: rng,
    );

    final rawFam = ((row['family_words'] as String?) ?? '').trim();
    final fam = rawFam.isEmpty
        ? (IeltsTierBank.forWord(key)?.familyWords ?? const <String>[])
        : rawFam.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    final conf = ((row['confusable'] as String?) ?? '').trim();
    final effectiveConf =
        conf.isNotEmpty ? conf : (IeltsTierBank.forWord(key)?.confusable ?? '');
    final tier = ((row['tier'] as String?) ?? '').trim();
    final bookLabel = ((row['book_label'] as String?) ?? '').trim();
    final decodedFsrs = FsrsScheduler.decodeCard(row['fsrs_json'] as String?) ??
        (box > 0
            ? FsrsScheduler.migrateFromLeitnerBox(
                wordKey: key,
                box: box,
                dueAtMs: row['due_at'] as int?,
                lastSeenAtMs: row['last_seen_at'] as int?,
                now: nowUtc,
              )
            : FsrsScheduler.newCard(key, now: nowUtc));

    return StudyCard(
      wordKey: key,
      word: word,
      phonetic: ((row['phonetic'] as String?) ?? '').trim(),
      meaning: meaning,
      meaningEcdict: richMeaning.isNotEmpty ? richMeaning : ecdict,
      box: box,
      isNew: isNew,
      isRetest: isRetest,
      options: choice?.options ?? const [],
      answerIndex: choice?.answerIndex ?? -1,
      bookLabel: bookLabel,
      tier: tier,
      familyWords: fam,
      confusable: effectiveConf,
      fsrsCard: decodedFsrs,
      audioMiss: ((row['audio_miss'] as int?) ?? 0) == 1,
    );
  }

  Future<StudyCard?> rebuildCard(String wordKey) async {
    final db = await AppDatabase.open();
    final key = wordKey.trim().toLowerCase();
    final nowUtc = FsrsScheduler.ensureUtc(DateTime.now());
    final rows = await db.rawQuery(
      '''
      SELECT * FROM (
        SELECT m.word_key AS word_key, m.word AS word,
               COALESCE(NULLIF(m.phonetic, ''), v.phonetic, '') AS phonetic,
               m.meaning_pdf AS meaning_pdf,
               COALESCE(m.pdf_truncated, 0) AS pdf_truncated,
               COALESCE(NULLIF(m.meaning_ecdict, ''), v.meaning, '') AS meaning_ecdict,
               COALESCE(r.box, 0) AS box,
               r.due_at AS due_at,
               r.last_seen_at AS last_seen_at,
               r.fsrs_json AS fsrs_json,
               COALESCE(r.audio_miss, 0) AS audio_miss,
               COALESCE(v.tier, '') AS tier,
               COALESCE(v.batch, '') AS batch,
               COALESCE(v.family_words, '') AS family_words,
               COALESCE(v.confusable, '') AS confusable,
               CASE WHEN v.word_key IS NOT NULL THEN '雅思核心' ELSE '词表' END AS book_label
        FROM my_words m
        LEFT JOIN vocab_book_word v ON v.book_id = ?2 AND v.word_key = m.word_key
        LEFT JOIN study_record r ON r.word_key = m.word_key
        WHERE m.word_key = ?1
        UNION ALL
        SELECT v.word_key AS word_key, v.word_key AS word,
               COALESCE(NULLIF(v.phonetic, ''), w.phonetic, '') AS phonetic,
               '' AS meaning_pdf,
               0 AS pdf_truncated,
               COALESCE(NULLIF(v.meaning, ''), w.translation, '') AS meaning_ecdict,
               COALESCE(r.box, 0) AS box,
               r.due_at AS due_at,
               r.last_seen_at AS last_seen_at,
               r.fsrs_json AS fsrs_json,
               COALESCE(r.audio_miss, 0) AS audio_miss,
               v.tier AS tier,
               v.batch AS batch,
               v.family_words AS family_words,
               v.confusable AS confusable,
               '雅思核心' AS book_label
        FROM vocab_book_word v
        LEFT JOIN words w ON w.word = v.word_key COLLATE NOCASE
        LEFT JOIN study_record r ON r.word_key = v.word_key
        WHERE v.book_id = ?2 AND v.word_key = ?1
          AND NOT EXISTS (SELECT 1 FROM my_words m2 WHERE m2.word_key = v.word_key)
        UNION ALL
        SELECT COALESCE(w.word, u.word_key) AS word_key,
               COALESCE(w.word, u.word_key) AS word,
               COALESCE(w.phonetic, '') AS phonetic, '' AS meaning_pdf,
               0 AS pdf_truncated,
               COALESCE(NULLIF(u.meaning, ''), w.translation, '') AS meaning_ecdict,
               COALESCE(r.box, 0) AS box,
               r.due_at AS due_at,
               r.last_seen_at AS last_seen_at,
               r.fsrs_json AS fsrs_json,
               COALESCE(r.audio_miss, 0) AS audio_miss,
               '' AS tier, '' AS batch, '' AS family_words, '' AS confusable,
               '收藏本' AS book_label
        FROM user_added_words u
        LEFT JOIN words w ON w.word = u.word_key COLLATE NOCASE
        LEFT JOIN study_record r ON r.word_key = u.word_key
        WHERE u.word_key = ?1
          AND NOT EXISTS (SELECT 1 FROM my_words m2 WHERE m2.word_key = u.word_key)
          AND NOT EXISTS (
            SELECT 1 FROM vocab_book_word v2
            WHERE v2.book_id = ?2 AND v2.word_key = u.word_key
          )
      )
      LIMIT 1
      ''',
      [key, AppDatabase.ieltsCoreBookId],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final lex = await WordLexicon.load(db);
    return _card(
      row: row,
      box: (row['box'] as int?) ?? 0,
      isNew: false,
      isRetest: true,
      lex: lex,
      rng: math.Random(),
      nowUtc: nowUtc,
    );
  }
}
