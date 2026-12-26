import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../study/fsrs_scheduler.dart';
import '../vocab/ielts_tier_bank.dart';

/// 数据库入口（v0.15.0：schema 9）。
///
/// 在原有词库与用户表基础上，新增：
/// - `study_record`：FSRS-6 列（`fsrs_json` / `fsrs_state` / `fsrs_stability` /
///   `fsrs_difficulty` / `fsrs_reps` / `fsrs_lapses`）+ 只读快照 `legacy_box` +
///   听觉漏词（`audio_miss` / `audio_miss_count`）；
/// - `study_log`：新增 `rating`（1–4）；
/// - `vocab_book` / `vocab_book_word`：多词本与 1,304 词精确分层。
///
/// 迁移动作幂等：保留所有历史 `box` / `study_record` / `daily_stat` / `spelling_round`，
/// 对 `started = 1 AND fsrs_json IS NULL` 的记录一次性只读迁移至 FSRS-6。
class AppDatabase {
  AppDatabase._();

  static const String assetPath = 'assets/db/dict.sqlite';
  static const String synonymsAsset = 'assets/data/synonyms.json';
  static const String fileName = 'mw_english.db';
  static const String ieltsCoreBookId = 'ielts_core';
  static const String favoritesBookId = 'favorites';

  static const int _dictRevision = 1;

  /// schema 9（v0.15.0）：FSRS-6 + 听觉漏词 + 多词本分层。
  static const int _schemaVersion = 9;
  static int get schemaVersion => _schemaVersion;

  static Database? _db;
  static Future<Database>? _opening;
  static bool _synonymsSeeded = false;
  static bool _tiersSeeded = false;

  /// 拿到数据库文件路径。
  static Future<String> dbFilePath() async {
    final dir = await getDatabasesPath();
    return p.join(dir, fileName);
  }

  /// 拿到数据库连接。
  static Future<Database> open() {
    final existing = _db;
    if (existing != null) return Future.value(existing);
    return _opening ??= _openInternal().then((db) {
      _db = db;
      _opening = null;
      return db;
    }).catchError((Object e) {
      _opening = null;
      throw DatabaseUnavailable(e);
    });
  }

  /// 关闭连接。测试、热重载与快照恢复前用。
  static Future<void> close() async {
    final db = _db;
    _db = null;
    _opening = null;
    _synonymsSeeded = false;
    _tiersSeeded = false;
    if (db != null && db.isOpen) await db.close();
  }

  static Future<Database> _openInternal() async {
    final dir = await getDatabasesPath();
    final path = p.join(dir, fileName);
    await _ensureAssetCopied(dir, path);

    final db = await openDatabase(
      path,
      version: _schemaVersion,
      onCreate: (db, version) => _migrate(db, 0),
      onUpgrade: (db, oldVersion, newVersion) => _migrate(db, oldVersion),
    );
    // 幂等自愈：即便全新安装（dict.sqlite 自带旧空壳表）、升级或恢复旧快照，都确保列齐全。
    await _ensureAllColumns(db);
    await _seedSynonyms(db);
    await _seedIeltsBooks(db);
    return db;
  }

  /// 升级：幂等补表 + 补列 + 修正旧词条 + `leitner_box` 只读迁移到 FSRS-6。
  static Future<void> _migrate(Database db, int oldVersion) async {
    await _createUserTables(db);
    if (oldVersion >= _schemaVersion) return;

    await _ensureAllColumns(db);
    await _fixTakeEntry(db);
    await migrateLeitnerToFsrs(db);
  }

  /// 幂等补齐所有运行期必需列（覆盖 `dict.sqlite` 自带的旧空壳 `study_record` / `study_log`）。
  static Future<void> _ensureAllColumns(Database db) async {
    final cols = await _columnsOf(db, 'study_record');
    await _ensureColumn(db, 'study_record', cols, 'started', 'INTEGER NOT NULL DEFAULT 0');
    await _ensureColumn(db, 'study_record', cols, 'retest', 'INTEGER NOT NULL DEFAULT 0');
    await _ensureColumn(db, 'study_record', cols, 'peak_box', 'INTEGER NOT NULL DEFAULT 0');
    // v0.15.0 (schema 9)
    await _ensureColumn(db, 'study_record', cols, 'fsrs_json', 'TEXT');
    await _ensureColumn(db, 'study_record', cols, 'fsrs_state', 'INTEGER NOT NULL DEFAULT 0');
    await _ensureColumn(db, 'study_record', cols, 'fsrs_stability', 'REAL NOT NULL DEFAULT 0');
    await _ensureColumn(db, 'study_record', cols, 'fsrs_difficulty', 'REAL NOT NULL DEFAULT 0');
    await _ensureColumn(db, 'study_record', cols, 'fsrs_reps', 'INTEGER NOT NULL DEFAULT 0');
    await _ensureColumn(db, 'study_record', cols, 'fsrs_lapses', 'INTEGER NOT NULL DEFAULT 0');
    await _ensureColumn(db, 'study_record', cols, 'legacy_box', 'INTEGER');
    await _ensureColumn(db, 'study_record', cols, 'audio_miss', 'INTEGER NOT NULL DEFAULT 0');
    await _ensureColumn(db, 'study_record', cols, 'audio_miss_count', 'INTEGER NOT NULL DEFAULT 0');

    final logCols = await _columnsOf(db, 'study_log');
    await _ensureColumn(db, 'study_log', logCols, 'rating', 'INTEGER');

    final addedCols = await _columnsOf(db, 'user_added_words');
    await _ensureColumn(db, 'user_added_words', addedCols, 'meaning', "TEXT NOT NULL DEFAULT ''");
    await _ensureColumn(db, 'user_added_words', addedCols, 'batch_id', 'INTEGER');
  }

  static Future<Set<String>> _columnsOf(DatabaseExecutor db, String table) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    return rows.map((r) => r['name'] as String).toSet();
  }

  static Future<void> _ensureColumn(
    DatabaseExecutor db,
    String table,
    Set<String> existing,
    String name,
    String def,
  ) async {
    if (existing.contains(name)) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $name $def');
    existing.add(name);
  }

  /// 只读迁移：`leitner_box` 1–6 → FSRS-6 卡片状态（强 UTC，幂等）。
  ///
  /// 严禁覆盖已有 `legacy_box` 快照；已迁移过（`fsrs_json IS NOT NULL`）的记录跳过。
  static Future<int> migrateLeitnerToFsrs(
    DatabaseExecutor db, {
    DateTime? now,
  }) async {
    final rows = await db.query(
      'study_record',
      columns: [
        'word_key',
        'box',
        'legacy_box',
        'due_at',
        'last_seen_at',
        'correct_count',
        'wrong_count',
        'started',
      ],
      where: 'started = 1 AND (fsrs_json IS NULL OR fsrs_json = \'\')',
    );
    if (rows.isEmpty) return 0;

    final nowUtc = FsrsScheduler.ensureUtc(now ?? DateTime.now());
    var migrated = 0;
    for (final r in rows) {
      final wordKey = r['word_key'] as String;
      final box = (r['box'] as int?) ?? 0;
      final legacyBox = (r['legacy_box'] as int?) ?? box;
      final dueAtMs = (r['due_at'] as int?);
      final lastSeenAtMs = (r['last_seen_at'] as int?);
      final reps = ((r['correct_count'] as int?) ?? 0) +
          ((r['wrong_count'] as int?) ?? 0);
      final lapses = (r['wrong_count'] as int?) ?? 0;

      final card = FsrsScheduler.migrateFromLeitnerBox(
        wordKey: wordKey,
        box: box,
        dueAtMs: dueAtMs,
        lastSeenAtMs: lastSeenAtMs,
        now: nowUtc,
      );

      await db.update(
        'study_record',
        {
          'legacy_box': legacyBox,
          'fsrs_json': FsrsScheduler.encodeCard(card),
          'fsrs_state': card.state.value,
          'fsrs_stability': card.stability ?? 0.0,
          'fsrs_difficulty': card.difficulty ?? 0.0,
          'fsrs_reps': reps,
          'fsrs_lapses': lapses,
        },
        where: 'word_key = ?',
        whereArgs: [wordKey],
      );
      migrated++;
    }
    return migrated;
  }

  static Future<void> _fixTakeEntry(Database db) async {
    const broken = 'take';
    const fixed = 'take advantage of';
    const fixedMeaning = 'phr. 利用；欺骗；利用，占便宜，欺骗；占......的便宜';

    final rows = await db.query(
      'my_words',
      columns: ['no', 'word', 'meaning_pdf'],
      where: 'no = 257',
      limit: 1,
    );
    if (rows.isEmpty) return;
    final row = rows.first;
    final word = ((row['word'] as String?) ?? '').trim();
    final meaning = ((row['meaning_pdf'] as String?) ?? '').trim();
    if (word != broken || !meaning.startsWith('advantage of')) return;

    await db.update(
      'my_words',
      {
        'word': fixed,
        'word_key': fixed,
        'phonetic': '',
        'meaning_pdf': fixedMeaning,
        'meaning_ecdict': '',
      },
      where: 'no = 257',
    );
    for (final table in ['study_record', 'user_added_words', 'synonyms']) {
      await db.delete(table, where: 'word_key = ?', whereArgs: [fixed]);
      await db.update(
        table,
        {'word_key': fixed},
        where: 'word_key = ?',
        whereArgs: [broken],
      );
    }
  }

  static Future<void> _ensureAssetCopied(String dir, String path) async {
    final file = File(path);
    if (await file.exists()) return;

    await Directory(dir).create(recursive: true);
    final data = await rootBundle.load(assetPath);
    await file.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
  }

  static Future<void> _createUserTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS study_record(
        word_key         TEXT PRIMARY KEY,
        box              INTEGER NOT NULL DEFAULT 0,
        due_at           INTEGER NOT NULL,
        streak           INTEGER NOT NULL DEFAULT 0,
        correct_count    INTEGER NOT NULL DEFAULT 0,
        wrong_count      INTEGER NOT NULL DEFAULT 0,
        first_seen_at    INTEGER NOT NULL,
        last_seen_at     INTEGER,
        starred          INTEGER NOT NULL DEFAULT 0,
        killed           INTEGER NOT NULL DEFAULT 0,
        started          INTEGER NOT NULL DEFAULT 0,
        retest           INTEGER NOT NULL DEFAULT 0,
        peak_box         INTEGER NOT NULL DEFAULT 0,
        fsrs_json        TEXT,
        fsrs_state       INTEGER NOT NULL DEFAULT 0,
        fsrs_stability   REAL NOT NULL DEFAULT 0,
        fsrs_difficulty  REAL NOT NULL DEFAULT 0,
        fsrs_reps        INTEGER NOT NULL DEFAULT 0,
        fsrs_lapses      INTEGER NOT NULL DEFAULT 0,
        legacy_box       INTEGER,
        audio_miss       INTEGER NOT NULL DEFAULT 0,
        audio_miss_count INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_record_due ON study_record(killed, due_at)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS study_log(
        id            INTEGER PRIMARY KEY AUTOINCREMENT,
        word_key      TEXT NOT NULL,
        at            INTEGER NOT NULL,
        correct       INTEGER NOT NULL,
        question_type TEXT,
        rating        INTEGER
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_log_at ON study_log(at)');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS settings(
        key   TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS daily_stat(
        day      TEXT NOT NULL,
        word_key TEXT NOT NULL,
        kind     INTEGER NOT NULL DEFAULT 1,
        at       INTEGER NOT NULL,
        PRIMARY KEY(day, word_key)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS synonyms(
        word_key    TEXT NOT NULL,
        syn_key     TEXT NOT NULL,
        distinction TEXT NOT NULL,
        rank        INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(word_key, syn_key)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_syn_word ON synonyms(word_key)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_added_words(
        word_key TEXT PRIMARY KEY,
        added_at INTEGER NOT NULL,
        meaning  TEXT NOT NULL DEFAULT '',
        batch_id INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS import_batch(
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        file_name   TEXT NOT NULL,
        imported_at INTEGER NOT NULL,
        word_count  INTEGER NOT NULL,
        skipped     INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS article(
        id           INTEGER PRIMARY KEY AUTOINCREMENT,
        title        TEXT NOT NULL,
        body         TEXT NOT NULL,
        target_words TEXT NOT NULL,
        word_count   INTEGER NOT NULL,
        rare_ratio   REAL NOT NULL DEFAULT 0,
        model        TEXT NOT NULL DEFAULT '',
        created_at   INTEGER NOT NULL,
        read_at      INTEGER
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_article_at ON article(created_at)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS article_word(
        article_id INTEGER NOT NULL,
        word_key   TEXT NOT NULL,
        PRIMARY KEY(article_id, word_key)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_article_word ON article_word(word_key)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS spelling_round(
        id      INTEGER PRIMARY KEY AUTOINCREMENT,
        day     TEXT NOT NULL,
        total   INTEGER NOT NULL,
        correct INTEGER NOT NULL,
        at      INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_spelling_day ON spelling_round(day)',
    );

    // 多词本与精确分层（v0.15.0）
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vocab_book(
        id          TEXT PRIMARY KEY,
        name        TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        created_at  INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS vocab_book_word(
        book_id      TEXT NOT NULL,
        word_key     TEXT NOT NULL,
        tier         TEXT NOT NULL DEFAULT '',
        batch        TEXT NOT NULL DEFAULT '',
        tier_order   INTEGER NOT NULL DEFAULT 0,
        headword     TEXT NOT NULL DEFAULT '',
        family_words TEXT NOT NULL DEFAULT '',
        confusable   TEXT NOT NULL DEFAULT '',
        meaning      TEXT NOT NULL DEFAULT '',
        phonetic     TEXT NOT NULL DEFAULT '',
        added_at     INTEGER NOT NULL,
        PRIMARY KEY(book_id, word_key)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_book_tier ON vocab_book_word(book_id, tier, tier_order)',
    );

    await db.insert(
      'settings',
      {'key': 'dict_revision', 'value': _dictRevision.toString()},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  static Future<void> _seedSynonyms(Database db) async {
    if (_synonymsSeeded) return;
    final count = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM synonyms'),
        ) ??
        0;
    if (count > 0) {
      _synonymsSeeded = true;
      return;
    }

    try {
      final raw = await rootBundle.loadString(synonymsAsset);
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;

      final batch = db.batch();
      decoded.forEach((key, value) {
        if (value is! List) return;
        final wordKey = key.toString();
        var rank = 0;
        for (final item in value) {
          if (item is! Map) continue;
          final syn = (item['w'] ?? '').toString().trim().toLowerCase();
          final dist = (item['dist'] ?? '').toString().trim();
          if (syn.isEmpty || dist.isEmpty) continue;
          batch.insert(
            'synonyms',
            {
              'word_key': wordKey,
              'syn_key': syn,
              'distinction': dist,
              'rank': rank++,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      });
      await batch.commit(noResult: true);
      _synonymsSeeded = true;
    } catch (_) {
      _synonymsSeeded = true;
    }
  }

  /// 幂等灌入 1,304 词精确分层到 `vocab_book` / `vocab_book_word`。
  static Future<int> seedIeltsCoreBook(
    Database db, {
    List<IeltsTierItem>? items,
    DateTime? now,
  }) async {
    final sourceItems = items ?? IeltsTierBank.all;
    final ts = FsrsScheduler.ensureUtc(now ?? DateTime.now()).millisecondsSinceEpoch;

    await db.insert(
      'vocab_book',
      {
        'id': ieltsCoreBookId,
        'name': '雅思核心',
        'description': '1,304 词分层：Tier 1A 优先主队列，Tier 2 挂靠，Tier 3 冷存档',
        'created_at': ts,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    await db.insert(
      'vocab_book',
      {
        'id': favoritesBookId,
        'name': '收藏本',
        'description': '自加 / 导入词与星标重点词',
        'created_at': ts,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );

    if (sourceItems.isEmpty) return 0;

    final existing = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM vocab_book_word WHERE book_id = ?',
            [ieltsCoreBookId],
          ),
        ) ??
        0;
    if (existing >= sourceItems.length) return 0;

    final batch = db.batch();
    for (var i = 0; i < sourceItems.length; i++) {
      final item = sourceItems[i];
      batch.insert(
        'vocab_book_word',
        {
          'book_id': ieltsCoreBookId,
          'word_key': item.wordKey,
          'tier': item.tier,
          'batch': item.batch,
          'tier_order': item.order,
          'headword': item.headword,
          'family_words': item.familyWords.join(','),
          'confusable': item.confusable,
          'meaning': item.meaning,
          'phonetic': item.phonetic,
          'added_at': ts + i,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
    return sourceItems.length;
  }

  static Future<void> _seedIeltsBooks(Database db) async {
    if (_tiersSeeded) return;
    try {
      await IeltsTierBank.ensureLoaded();
      await seedIeltsCoreBook(db);
    } catch (_) {
      // 缺少资源时不阻塞打开库。
    } finally {
      _tiersSeeded = true;
    }
  }
}

/// 数据库不可用。
class DatabaseUnavailable implements Exception {
  DatabaseUnavailable(this.cause);

  final Object cause;

  @override
  String toString() => '本地数据库打不开：$cause';
}
