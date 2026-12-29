import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, Database;

import '../db/app_database.dart';
import '../study/fsrs_scheduler.dart';
import '../study/word_lexicon.dart';

/// 本地快照备份与恢复（v0.15.0）。
///
/// - **严禁**导出或触碰 `flutter_secure_storage` 里的 DeepSeek API Key；
/// - 支持 JSON 快照（跨版本可读、自带校验）和 SQLite 整库快照；
/// - 恢复前自动保存一份 `pre_restore_backup.sqlite`，失败立即回滚。
class BackupService {
  const BackupService._();

  static const String formatTag = 'mw-english-backup';
  static const int backupFormatVersion = 1;

  /// 只备份用户数据表，词典只读表（words / my_words / roots / synonyms）不塞进 JSON。
  static const List<String> userTables = <String>[
    'study_record',
    'study_log',
    'daily_stat',
    'settings',
    'user_added_words',
    'import_batch',
    'article',
    'article_word',
    'spelling_round',
    'vocab_book',
    'vocab_book_word',
  ];

  /// 导出 JSON 快照字符串（纯函数可单测）。
  static Future<String> exportJsonFromDb(
    Database db, {
    String appVersion = '0.15.0',
    DateTime? now,
  }) async {
    final tables = <String, List<Map<String, Object?>>>{};
    for (final name in userTables) {
      final exists = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        [name],
      );
      if (exists.isEmpty) {
        tables[name] = const [];
        continue;
      }
      final rows = await db.query(name);
      tables[name] = rows
          .map((r) => Map<String, Object?>.from(r))
          .toList(growable: false);
    }

    final payload = <String, Object?>{
      'format': formatTag,
      'backupVersion': backupFormatVersion,
      'schemaVersion': AppDatabase.schemaVersion,
      'appVersion': appVersion,
      'exportedAtUtc': FsrsScheduler.ensureUtc(now ?? DateTime.now()).toIso8601String(),
      'tables': tables,
    };
    return jsonEncode(payload);
  }

  static const Set<String> _numericStudyCols = <String>{
    'box',
    'due_at',
    'streak',
    'correct_count',
    'wrong_count',
    'first_seen_at',
    'last_seen_at',
    'starred',
    'killed',
    'started',
    'retest',
    'peak_box',
    'fsrs_state',
    'fsrs_stability',
    'fsrs_difficulty',
    'fsrs_reps',
    'fsrs_lapses',
    'audio_miss',
    'audio_miss_count',
  };

  /// 校验 JSON 快照内容（纯函数，单测直测）。
  static Map<String, List<Map<String, Object?>>> parseAndValidateJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const BackupException('备份文件不是有效的 JSON 对象');
    }
    if (decoded['format'] != formatTag) {
      throw const BackupException('这不是 MW English 导出的备份文件');
    }
    final rawTables = decoded['tables'];
    if (rawTables is! Map<String, dynamic>) {
      throw const BackupException('备份文件缺少 tables 数据段');
    }
    final out = <String, List<Map<String, Object?>>>{};
    for (final table in userTables) {
      final list = rawTables[table];
      if (list == null) continue;
      if (list is! List) {
        throw BackupException('表 $table 格式异常');
      }
      final rows = <Map<String, Object?>>[];
      for (final item in list) {
        if (item is! Map) {
          throw BackupException('表 $table 存在非对象记录');
        }
        final mapped = item.map((k, v) => MapEntry(k.toString(), v));
        if (table == 'study_record') {
          for (final col in _numericStudyCols) {
            final v = mapped[col];
            if (v != null && v is! num) {
              throw BackupException('表 study_record 字段 $col 数值类型异常');
            }
          }
        }
        rows.add(mapped);
      }
      out[table] = rows;
    }
    return out;
  }

  /// 校验 SQLite 文件头（16 字节魔数 `SQLite format 3\0`）。
  static bool isSqliteBytes(Uint8List bytes) {
    if (bytes.length < 100) return false;
    const magic = 'SQLite format 3\u0000';
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic.codeUnitAt(i)) return false;
    }
    return true;
  }

  /// 将 JSON 快照写回数据库（单事务，仅覆盖备份中包含的表列）。
  static Future<int> restoreJsonToDb(
    Database db,
    String rawJson, {
    DateTime? now,
  }) async {
    final tables = parseAndValidateJson(rawJson);
    var totalRows = 0;

    await db.transaction((txn) async {
      for (final table in userTables) {
        final rows = tables[table];
        if (rows == null) continue;
        final exists = await txn.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
          [table],
        );
        if (exists.isEmpty) continue;

        final validCols = (await txn.rawQuery('PRAGMA table_info($table)'))
            .map((r) => r['name'] as String)
            .toSet();

        await txn.delete(table);
        for (final row in rows) {
          final filtered = <String, Object?>{
            for (final entry in row.entries)
              if (validCols.contains(entry.key)) entry.key: entry.value,
          };
          if (filtered.isEmpty) continue;
          await txn.insert(
            table,
            filtered,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          totalRows++;
        }
      }
      await AppDatabase.migrateLeitnerToFsrs(txn, now: now);
    });
    return totalRows;
  }

  /// 导出当前库 JSON 字节（供 `file_selector` 保存）。
  static Future<Uint8List> exportJsonBytes() async {
    final db = await AppDatabase.open();
    final json = await exportJsonFromDb(db);
    return Uint8List.fromList(utf8.encode(json));
  }

  /// 导出当前库 SQLite 整库快照字节（在互斥锁内先 checkpoint TRUNCATE 后读盘防撕裂）。
  static Future<Uint8List> exportSqliteBytes() => AppDatabase.runExclusive(() async {
        final db = await AppDatabase.open();
        try {
          await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
        } catch (_) {
          // 非 WAL 模式忽略。
        }
        final path = await AppDatabase.dbFilePath();
        final file = File(path);
        if (!await file.exists()) {
          throw const BackupException('找不到本地数据库文件');
        }
        return file.readAsBytes();
      });

  /// 在覆盖恢复前保存一份本地回滚快照（调用方须已在互斥锁或 checkpoint 后）。
  static Future<String> savePreRestoreBackup() async {
    final path = await AppDatabase.dbFilePath();
    final src = File(path);
    final dir = p.dirname(path);
    final backupPath = p.join(dir, 'pre_restore_backup.sqlite');
    if (await src.exists()) {
      await src.copy(backupPath);
    }
    return backupPath;
  }

  /// 从 JSON 字节恢复（先校验，再锁内 checkpoint 备份与事务恢复，最后清缓存）。
  static Future<int> restoreFromJsonBytes(Uint8List bytes) async {
    final raw = utf8.decode(bytes);
    parseAndValidateJson(raw);
    return AppDatabase.runExclusive(() async {
      final db = await AppDatabase.open();
      try {
        await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      } catch (_) {}
      await savePreRestoreBackup();
      final count = await restoreJsonToDb(db, raw);
      WordLexicon.resetCache();
      return count;
    });
  }

  /// 从 SQLite 快照字节恢复（校验文件头 + 清理 WAL/SHM + quick_check + 失败自动回滚）。
  static Future<void> restoreFromSqliteBytes(Uint8List bytes) async {
    if (!isSqliteBytes(bytes)) {
      throw const BackupException('不是有效的 SQLite 数据库快照文件');
    }
    return AppDatabase.runExclusive(() async {
      final path = await AppDatabase.dbFilePath();
      try {
        final db = await AppDatabase.open();
        await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      } catch (_) {}
      final backupPath = await savePreRestoreBackup();
      final target = File(path);
      await AppDatabase.close();
      await AppDatabase.cleanSidecarFiles(path);
      try {
        final tmp = File('$path.restoring');
        await tmp.writeAsBytes(bytes, flush: true);
        await tmp.rename(path);
        // 立刻打开并做完整性校验与核心表检查。
        final db = await AppDatabase.open();
        final qc = await db.rawQuery('PRAGMA quick_check');
        final qcVal = qc.isEmpty ? '' : (qc.first.values.first?.toString() ?? '').toLowerCase();
        if (qcVal != 'ok') {
          throw BackupException('数据库完整性校验失败：$qcVal');
        }
        for (final requiredTable in const ['study_record', 'my_words', 'words']) {
          final check = await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
            [requiredTable],
          );
          if (check.isEmpty) {
            throw BackupException('快照中缺少必需数据表 $requiredTable');
          }
        }
        final dictCount = (await db.rawQuery('SELECT COUNT(*) AS c FROM words'))
                .first['c'] as int? ??
            0;
        if (dictCount <= 0) {
          throw const BackupException('快照中词典表 words 为空');
        }
        WordLexicon.resetCache();
      } catch (e) {
        // 回滚（同样先清理失败快照残留的 WAL/SHM）
        await AppDatabase.close();
        await AppDatabase.cleanSidecarFiles(path);
        final bk = File(backupPath);
        if (await bk.exists()) {
          await bk.copy(target.path);
        }
        WordLexicon.resetCache();
        if (e is BackupException) rethrow;
        throw BackupException('恢复失败已自动回滚：$e');
      }
    });
  }
}

class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}
