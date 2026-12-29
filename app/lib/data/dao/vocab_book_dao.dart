import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, Sqflite;

import '../db/app_database.dart';
import '../study/fsrs_scheduler.dart';
import '../vocab/ielts_tier_bank.dart';

/// 词库分层统计快照。
class TierStats {
  const TierStats({
    this.tier1A = 0,
    this.tier1B = 0,
    this.tier2 = 0,
    this.tier3 = 0,
    this.audioMiss = 0,
  });

  final int tier1A;
  final int tier1B;
  final int tier2;
  final int tier3;
  final int audioMiss;

  int get total => tier1A + tier1B + tier2 + tier3;
}

/// 分层词库浏览条目。
class TierWordRowData {
  const TierWordRowData({
    required this.wordKey,
    required this.tier,
    required this.batch,
    required this.order,
    required this.meaning,
    required this.phonetic,
    required this.box,
    required this.headword,
    required this.familyWords,
    required this.confusable,
    required this.audioMiss,
    required this.killed,
  });

  final String wordKey;
  final String tier;
  final String batch;
  final int order;
  final String meaning;
  final String phonetic;
  final int box;
  final String headword;
  final List<String> familyWords;
  final String confusable;
  final bool audioMiss;
  final bool killed;
}

/// 熟词快筛候选词。
class ScreenWordItem {
  const ScreenWordItem({
    required this.wordKey,
    required this.phonetic,
    required this.meaning,
    required this.tier,
    required this.box,
  });

  final String wordKey;
  final String phonetic;
  final String meaning;
  final String tier;
  final int box;
}

/// 多词本与精确分层 DAO（v0.15.0）。
class VocabBookDao {
  const VocabBookDao();

  /// 统计各 Tier 词数与听觉漏词数。
  Future<TierStats> tierStats() async {
    final db = await AppDatabase.open();
    final rows = await db.rawQuery(
      'SELECT tier, COUNT(*) AS c FROM vocab_book_word '
      'WHERE book_id = ? GROUP BY tier',
      [AppDatabase.ieltsCoreBookId],
    );
    var t1a = 0, t1b = 0, t2 = 0, t3 = 0;
    for (final r in rows) {
      final c = (r['c'] as int?) ?? 0;
      switch (r['tier']) {
        case '1A':
          t1a = c;
        case '1B':
          t1b = c;
        case '2':
          t2 = c;
        case '3':
          t3 = c;
      }
    }
    final miss = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM study_record WHERE audio_miss = 1 AND killed = 0',
          ),
        ) ??
        0;
    return TierStats(
      tier1A: t1a,
      tier1B: t1b,
      tier2: t2,
      tier3: t3,
      audioMiss: miss,
    );
  }

  /// 按分层（`'1A'` / `'1B'` / `'2'` / `'3'` / `'audio_miss'`）读词列表。
  Future<List<TierWordRowData>> loadByFilter(String filter, {int limit = 1500}) async {
    final db = await AppDatabase.open();
    final List<Map<String, Object?>> rows;
    if (filter == 'audio_miss') {
      rows = await db.rawQuery(
        '''
        SELECT r.word_key AS word_key,
               COALESCE(v.tier, '') AS tier,
               COALESCE(v.batch, '') AS batch,
               COALESCE(v.tier_order, 0) AS tier_order,
               COALESCE(NULLIF(m.meaning_pdf, ''), NULLIF(v.meaning, ''), NULLIF(u.meaning, ''), w.translation, '') AS meaning,
               COALESCE(NULLIF(m.phonetic, ''), NULLIF(v.phonetic, ''), w.phonetic, '') AS phonetic,
               COALESCE(r.box, 0) AS box,
               COALESCE(v.headword, '') AS headword,
               COALESCE(v.family_words, '') AS family_words,
               COALESCE(v.confusable, '') AS confusable,
               COALESCE(r.audio_miss, 0) AS audio_miss,
               COALESCE(r.killed, 0) AS killed
        FROM study_record r
        LEFT JOIN vocab_book_word v ON v.book_id = ? AND v.word_key = r.word_key
        LEFT JOIN my_words m ON m.word_key = r.word_key
        LEFT JOIN user_added_words u ON u.word_key = r.word_key
        LEFT JOIN words w ON w.word = r.word_key
        WHERE r.audio_miss = 1 AND r.killed = 0
        ORDER BY r.audio_miss_count DESC, r.word_key ASC
        LIMIT ?
        ''',
        [AppDatabase.ieltsCoreBookId, limit],
      );
    } else {
      rows = await db.rawQuery(
        '''
        SELECT v.word_key,
               v.tier,
               v.batch,
               v.tier_order,
               COALESCE(NULLIF(v.meaning, ''), NULLIF(m.meaning_pdf, ''), w.translation, '') AS meaning,
               COALESCE(NULLIF(v.phonetic, ''), NULLIF(m.phonetic, ''), w.phonetic, '') AS phonetic,
               CASE WHEN COALESCE(r.started, 0) = 1 THEN COALESCE(r.box, 0) ELSE 0 END AS box,
               v.headword,
               v.family_words,
               v.confusable,
               COALESCE(r.audio_miss, 0) AS audio_miss,
               COALESCE(r.killed, 0) AS killed
        FROM vocab_book_word v
        LEFT JOIN my_words m ON m.word_key = v.word_key
        LEFT JOIN words w ON w.word = v.word_key
        LEFT JOIN study_record r ON r.word_key = v.word_key
        WHERE v.book_id = ? AND v.tier = ?
        ORDER BY v.tier_order ASC, v.word_key ASC
        LIMIT ?
        ''',
        [AppDatabase.ieltsCoreBookId, filter, limit],
      );
    }

    return rows.map((r) {
      final fam = ((r['family_words'] as String?) ?? '')
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      return TierWordRowData(
        wordKey: r['word_key'] as String,
        tier: (r['tier'] as String?) ?? '',
        batch: (r['batch'] as String?) ?? '',
        order: (r['tier_order'] as int?) ?? 0,
        meaning: (r['meaning'] as String?) ?? '',
        phonetic: (r['phonetic'] as String?) ?? '',
        box: (r['box'] as int?) ?? 0,
        headword: (r['headword'] as String?) ?? '',
        familyWords: fam,
        confusable: (r['confusable'] as String?) ?? '',
        audioMiss: ((r['audio_miss'] as int?) ?? 0) == 1,
        killed: ((r['killed'] as int?) ?? 0) == 1,
      );
    }).toList();
  }

  /// 读取熟词快筛候选（未斩且未到 box 6 的词，默认 Tier 1A）。
  Future<List<ScreenWordItem>> loadScreenCandidates({
    String tier = '1A',
    int limit = 120,
  }) async {
    final db = await AppDatabase.open();
    final rows = await db.rawQuery(
      '''
      SELECT v.word_key,
             COALESCE(NULLIF(v.phonetic, ''), NULLIF(m.phonetic, ''), w.phonetic, '') AS phonetic,
             COALESCE(NULLIF(v.meaning, ''), NULLIF(m.meaning_pdf, ''), w.translation, '') AS meaning,
             v.tier,
             CASE WHEN COALESCE(r.started, 0) = 1 THEN COALESCE(r.box, 0) ELSE 0 END AS box
      FROM vocab_book_word v
      LEFT JOIN my_words m ON m.word_key = v.word_key
      LEFT JOIN words w ON w.word = v.word_key
      LEFT JOIN study_record r ON r.word_key = v.word_key
      WHERE v.book_id = ?
        AND v.tier = ?
        AND COALESCE(r.killed, 0) = 0
        AND (COALESCE(r.started, 0) = 0 OR COALESCE(r.box, 0) < 6)
      ORDER BY COALESCE(r.started, 0) ASC, v.tier_order ASC, v.word_key ASC
      LIMIT ?
      ''',
      [AppDatabase.ieltsCoreBookId, tier, limit],
    );
    return rows
        .map(
          (r) => ScreenWordItem(
            wordKey: r['word_key'] as String,
            phonetic: (r['phonetic'] as String?) ?? '',
            meaning: (r['meaning'] as String?) ?? '',
            tier: (r['tier'] as String?) ?? '',
            box: (r['box'] as int?) ?? 0,
          ),
        )
        .toList();
  }

  /// 熟词快筛批量提交（单事务：标已掌握 / 标斩词）。
  Future<({int mastered, int killed})> batchScreen({
    required Iterable<String> masteredKeys,
    required Iterable<String> killedKeys,
    DateTime? now,
  }) async {
    final mSet = masteredKeys
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final kSet = killedKeys
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty && !mSet.contains(e))
        .toSet();
    if (mSet.isEmpty && kSet.isEmpty) return (mastered: 0, killed: 0);

    final db = await AppDatabase.open();
    final nowUtc = FsrsScheduler.ensureUtc(now ?? DateTime.now());
    final nowMs = nowUtc.millisecondsSinceEpoch;

    return db.transaction((txn) async {
      for (final key in mSet) {
        final card = FsrsScheduler.masteredCard(key, now: nowUtc);
        final rows = await txn.query(
          'study_record',
          columns: ['word_key', 'first_seen_at', 'streak', 'legacy_box', 'box'],
          where: 'word_key = ?',
          whereArgs: [key],
          limit: 1,
        );
        if (rows.isEmpty) {
          await txn.insert(
            'study_record',
            {
              'word_key': key,
              'box': 6,
              'due_at': card.due.millisecondsSinceEpoch,
              'streak': 3,
              'correct_count': 1,
              'wrong_count': 0,
              'first_seen_at': nowMs,
              'last_seen_at': nowMs,
              'starred': 0,
              'killed': 0,
              'started': 1,
              'retest': 0,
              'peak_box': 6,
              'audio_miss': 0,
              'audio_miss_count': 0,
              'fsrs_json': FsrsScheduler.encodeCard(card),
              'fsrs_state': card.state.value,
              'fsrs_stability': card.stability ?? 30.0,
              'fsrs_difficulty': card.difficulty ?? 3.5,
              'fsrs_reps': 1,
              'fsrs_lapses': 0,
              'legacy_box': 0,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        } else {
          final r = rows.first;
          final prevStreak = (r['streak'] as int?) ?? 0;
          final prevFirst = (r['first_seen_at'] as int?) ?? 0;
          await txn.update(
            'study_record',
            {
              'box': 6,
              'due_at': card.due.millisecondsSinceEpoch,
              'streak': prevStreak < 3 ? 3 : prevStreak,
              'first_seen_at': prevFirst > 0 ? prevFirst : nowMs,
              'last_seen_at': nowMs,
              'killed': 0,
              'started': 1,
              'retest': 0,
              'peak_box': 6,
              'audio_miss': 0,
              'audio_miss_count': 0,
              'legacy_box': (r['legacy_box'] as int?) ?? (r['box'] as int? ?? 0),
              'fsrs_json': FsrsScheduler.encodeCard(card),
              'fsrs_state': card.state.value,
              'fsrs_stability': card.stability ?? 30.0,
              'fsrs_difficulty': card.difficulty ?? 3.5,
            },
            where: 'word_key = ?',
            whereArgs: [key],
          );
        }
      }

      for (final key in kSet) {
        final rows = await txn.query(
          'study_record',
          columns: ['word_key'],
          where: 'word_key = ?',
          whereArgs: [key],
          limit: 1,
        );
        if (rows.isEmpty) {
          await txn.insert(
            'study_record',
            {
              'word_key': key,
              'box': 0,
              'due_at': nowMs,
              'first_seen_at': 0,
              'starred': 0,
              'killed': 1,
              'started': 0,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        } else {
          await txn.update(
            'study_record',
            {'killed': 1},
            where: 'word_key = ?',
            whereArgs: [key],
          );
        }
      }

      return (mastered: mSet.length, killed: kSet.length);
    });
  }

  /// 手动触发同步/补齐 1,304 词分层词库。
  Future<int> syncIeltsCore() async {
    await IeltsTierBank.ensureLoaded();
    final db = await AppDatabase.open();
    return AppDatabase.seedIeltsCoreBook(db);
  }
}
