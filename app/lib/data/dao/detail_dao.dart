import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, Database, Sqflite;

import '../db/app_database.dart';
import '../examples/example_bank.dart';
import '../models/word_detail.dart';
import '../study/near_words.dart';

/// 词条详情的数据装配。
///
/// 一个页面要的东西分散在四张表：`my_words`（820 词原文）、`words`（43,350
/// 词典）、`synonyms`（近义词）、`user_added_words` / `study_record`（用户状态）。
/// 全部在这里拼成一个 [WordDetail]，UI 只负责画。
class DetailDao {
  const DetailDao();

  /// `words.exchange` 的字段含义，顺序即界面顺序。
  static const Map<String, String> _exchangeLabels = {
    'p': '过去式',
    'd': '过去分词',
    'i': '现在分词',
    '3': '第三人称单数',
    's': '复数',
    'r': '比较级',
    't': '最高级',
  };

  /// 读一个词的完整详情。词库里都没有就返回 null。
  Future<WordDetail?> load(String wordKey, {String? displayWord}) async {
    final db = await AppDatabase.open();
    final key = wordKey.trim().toLowerCase();

    final mine = await db.query(
      'my_words',
      where: 'word_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    final dict = await db.query(
      'words',
      where: 'LOWER(word) = ?',
      whereArgs: [key],
      limit: 1,
    );
    // 导入的词可能不在内置词典里（v0.9.0）。
    final addedRows = await db.query(
      'user_added_words',
      columns: ['word_key', 'meaning'],
      where: 'word_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    // 14 个雅思核心/补充词不在 my_words 与 words 里，须兜底查 vocab_book_word。
    final bookRows = await db.query(
      'vocab_book_word',
      where: 'book_id = ? AND word_key = ?',
      whereArgs: [AppDatabase.ieltsCoreBookId, key],
      limit: 1,
    );
    if (mine.isEmpty && dict.isEmpty && addedRows.isEmpty && bookRows.isEmpty) {
      return null;
    }

    final my = mine.isEmpty ? null : mine.first;
    final dic = dict.isEmpty ? null : dict.first;
    final bk = bookRows.isEmpty ? null : bookRows.first;
    final addedMeaning = (addedRows.isEmpty
            ? ''
            : (addedRows.first['meaning'] as String?) ?? '')
        .trim();
    final bkMeaning = ((bk?['meaning'] as String?) ?? '').trim();
    final bkPhonetic = ((bk?['phonetic'] as String?) ?? '').trim();

    final starRows = await db.query(
      'study_record',
      columns: ['starred', 'box', 'started', 'killed'],
      where: 'word_key = ?',
      whereArgs: [key],
      limit: 1,
    );

    final forms = parseExchange((dic?['exchange'] as String?) ?? '');
    final record = starRows.isEmpty ? null : starRows.first;
    final started = ((record?['started'] as int?) ?? 0) == 1;
    // 学习池 = 820 + 自加词 + 雅思核心/分层词。
    final inPool = my != null || addedRows.isNotEmpty || bk != null;

    // 例句（v0.12.0）：只读资源，与库无关；缺资源时是空表，界面显示「暂无例句」。
    await ExampleBank.ensureLoaded();
    final examples = ExampleBank.forWord(key);

    // 释义取谁：820 词的单词本补充 > 导入时文件自带的 > 内置词典 > 分层词表兜底。
    final myMeaning = ((my?['meaning_ecdict'] as String?) ?? '').trim();
    final dictMeaning = ((dic?['translation'] as String?) ?? '').trim();
    final meaningEcdict = myMeaning.isNotEmpty
        ? myMeaning
        : (addedMeaning.isNotEmpty
            ? addedMeaning
            : (dictMeaning.isNotEmpty ? dictMeaning : bkMeaning));

    final myPhonetic = ((my?['phonetic'] as String?) ?? '').trim();
    final dicPhonetic = ((dic?['phonetic'] as String?) ?? '').trim();
    final phonetic = myPhonetic.isNotEmpty
        ? myPhonetic
        : (dicPhonetic.isNotEmpty ? dicPhonetic : bkPhonetic);

    return WordDetail(
      wordKey: key,
      word: displayWord ??
          (my?['word'] as String?) ??
          (dic?['word'] as String?) ??
          key,
      phonetic: phonetic,
      meaningPdf: (my?['meaning_pdf'] as String?) ?? '',
      pdfTruncated: ((my?['pdf_truncated'] as int?) ?? 0) == 1,
      meaningEcdict: meaningEcdict,
      pos: ((dic?['pos'] as String?) ?? (my?['pos'] as String?) ?? '').trim(),
      tag: ((my?['tag'] as String?) ?? (dic?['tag'] as String?) ?? '').trim(),
      collins: (dic?['collins'] as int?) ?? ((my?['collins'] as int?) ?? 0),
      no: my?['no'] as int?,
      // 箱位对学习池里的词都有意义：820 词与自加词都进调度，没学过按箱 0。
      // 星标空壳（started = 0）还没开学，也按箱 0 算；纯词典词给 null。
      box: inPool ? (started ? (record?['box'] as int? ?? 0) : 0) : null,
      isAdded: addedRows.isNotEmpty,
      killed: ((record?['killed'] as int?) ?? 0) == 1,
      starred: ((record?['starred'] as int?) ?? 0) == 1,
      forms: forms,
      synonyms: await _loadSynonyms(db, key),
      nearWords: await _loadNearWords(db, key, (dic?['frq'] as int?) ?? 0),
      examples: examples,
    );
  }

  /// 解析 `words.exchange`。
  ///
  /// 格式是 `p:abandoned/d:abandoned/i:abandoning/3:abandons`，另有 `0`/`1`
  /// 这类 ECDICT 内部标记，直接忽略。同一个词形重复出现时只留第一条
  /// （如 `p` 与 `d` 都是 `abandoned` 时两行都保留，因为标签不同）。
  static List<WordForm> parseExchange(String exchange) {
    if (exchange.trim().isEmpty) return const [];
    final out = <WordForm>[];
    final seen = <String>{};
    for (final part in exchange.split('/')) {
      final idx = part.indexOf(':');
      if (idx <= 0) continue;
      final code = part.substring(0, idx);
      final value = part.substring(idx + 1).trim();
      final label = _exchangeLabels[code];
      if (label == null || value.isEmpty) continue;
      if (!seen.add('$code:$value')) continue;
      out.add(WordForm(label: label, value: value));
    }
    return out;
  }

  Future<List<SynonymEntry>> _loadSynonyms(Database db, String key) async {
    final rows = await db.rawQuery(
      '''
      SELECT s.syn_key, s.distinction, w.translation, w.phonetic
      FROM synonyms s
      LEFT JOIN words w ON w.word = s.syn_key COLLATE NOCASE
      WHERE s.word_key = ?
      ORDER BY s.rank ASC
      ''',
      [key],
    );
    return rows.map((r) {
      final gloss = ((r['translation'] as String?) ?? '').split('\n').first.trim();
      return SynonymEntry(
        word: r['syn_key'] as String,
        distinction: r['distinction'] as String,
        gloss: gloss,
        phonetic: ((r['phonetic'] as String?) ?? '').trim(),
      );
    }).toList();
  }

  /// 形近词：先按「首字母 + 长度 ±2」把候选压到几千条，再算编辑距离。
  ///
  /// 43,350 词全量两两算是不可能在手机上做的（O(n·m)），所以必须有前置过滤。
  /// 词组（含空格）跳过——编辑距离对词组没有意义。
  Future<List<NearWord>> _loadNearWords(Database db, String key, int frq) async {
    if (key.isEmpty || key.contains(' ')) return const [];
    final len = key.length;
    if (len < 3) return const [];

    final rows = await db.rawQuery(
      '''
      SELECT word, translation, frq
      FROM words
      WHERE word LIKE ?1 ESCAPE '\\' AND LENGTH(word) BETWEEN ?2 AND ?3 AND LOWER(word) <> ?4
      ORDER BY CASE WHEN frq = 0 THEN 999999 ELSE frq END ASC
      LIMIT 4000
      ''',
      ['${key[0]}%', len - 2, len + 2, key],
    );

    final scored = <({String word, String gloss, int dist, int frq})>[];
    for (final r in rows) {
      final w = r['word'] as String;
      // 派生词不是形近词：eliminate → eliminated / eliminator、sketch → sketchy
      // 这类是同一个词的变形或派生，放在「形近词」里只会误导。
      if (isDerived(key, w)) continue;
      final d = editDistance(key, w, cap: 3);
      if (d <= 0 || d > 3) continue;
      final gloss = ((r['translation'] as String?) ?? '').split('\n').first.trim();
      scored.add((
        word: w,
        gloss: gloss,
        dist: d,
        frq: (r['frq'] as int?) ?? 0,
      ));
    }
    scored.sort((a, b) {
      final byDist = a.dist.compareTo(b.dist);
      if (byDist != 0) return byDist;
      return _frqRank(a.frq).compareTo(_frqRank(b.frq));
    });

    // 越像越好，最多 5 个；本词词频越低，形近词越要挑常用的
    return scored
        .take(5)
        .map((e) => NearWord(word: e.word, gloss: e.gloss, distance: e.dist))
        .toList();
  }

  static int _frqRank(int frq) => frq <= 0 ? 999999 : frq;

  /// 星标开关（事务防双击竞态）。没有学习记录时补一条空壳（`started = 0`）。
  Future<bool> toggleStar(String wordKey) async {
    final db = await AppDatabase.open();
    final key = wordKey.trim().toLowerCase();
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.transaction((txn) async {
      final rows = await txn.query(
        'study_record',
        columns: ['starred'],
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
            'due_at': now,
            'first_seen_at': 0,
            'starred': 1,
            'started': 0,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        return true;
      }
      final next = ((rows.first['starred'] as int?) ?? 0) == 1 ? 0 : 1;
      await txn.update(
        'study_record',
        {'starred': next},
        where: 'word_key = ?',
        whereArgs: [key],
      );
      return next == 1;
    });
  }

  /// 加入我的词表（自加）。已在 820 里就不动。
  ///
  /// v0.11.0：可以带释义。查词页加入的词可能是 43,350 词之外的短语/生僻词，
  /// 只写 `word_key` 的话释义就只能靠 `words.translation` 兜底，一旦词典里没有
  /// 就变成「未查到」（v0.9.0 踩过的同一类坑）。所以把查词页看到的那段释义
  /// 一起存进 `user_added_words.meaning`。
  Future<void> addToMyList(String wordKey, {String meaning = ''}) async {
    final db = await AppDatabase.open();
    final key = wordKey.trim().toLowerCase();
    final inBook = Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM my_words WHERE word_key = ?',
          [key],
        )) ??
        0;
    if (inBook > 0) return;
    await db.insert(
      'user_added_words',
      {
        'word_key': key,
        'added_at': DateTime.now().millisecondsSinceEpoch,
        'meaning': meaning.trim(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// 从自加词里移除（单事务，同时保护 `my_words` 与 `vocab_book_word` 雅思核心进度）。
  Future<void> removeFromMyList(String wordKey) async {
    final db = await AppDatabase.open();
    final key = wordKey.trim().toLowerCase();
    await db.transaction((txn) async {
      final inBook = Sqflite.firstIntValue(await txn.rawQuery(
            'SELECT COUNT(*) FROM my_words WHERE word_key = ?',
            [key],
          )) ??
          0;
      final inIelts = Sqflite.firstIntValue(await txn.rawQuery(
            'SELECT COUNT(*) FROM vocab_book_word WHERE book_id = ? AND word_key = ?',
            [AppDatabase.ieltsCoreBookId, key],
          )) ??
          0;
      await txn.delete(
        'user_added_words',
        where: 'word_key = ?',
        whereArgs: [key],
      );
      if (inBook == 0 && inIelts == 0) {
        await txn.delete(
          'study_record',
          where: 'word_key = ?',
          whereArgs: [key],
        );
      }
    });
  }
}
