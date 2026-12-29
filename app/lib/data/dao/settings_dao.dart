import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, Sqflite;

import '../../app/app_defaults.dart';
import '../db/app_database.dart';
import '../study/study_mode.dart';

/// `settings` 表的读写（v0.15.0 扩展双色主题、学习模式、双队列配比与 35 分钟熔断计时）。
class SettingsDao {
  const SettingsDao();

  static const String maskChineseKey = 'mask_chinese';
  static const String dailyTargetKey = 'daily_new_target';
  static const String autoSpeakKey = 'auto_speak';
  static const String themeModeKey = 'theme_mode';
  static const String studyModeKey = 'study_mode';
  static const String coreQuotaKey = 'core_daily_quota';
  static const String favQuotaKey = 'fav_daily_quota';
  static const String includeTier1BKey = 'include_tier_1b';
  static const String blindPauseKey = 'blind_pause_seconds';
  static const String blindAccentKey = 'blind_accent';
  static const String studySecondsPrefix = 'study_seconds_';

  /// 把目标夹进 10–50。
  static int clampDailyTarget(int value) => value.clamp(
        AppDefaults.minDailyNewWords,
        AppDefaults.maxDailyNewWords,
      );

  static int clampQueueQuota(int value) => value.clamp(0, 50);

  static int clampPauseSeconds(int value) => value.clamp(1, 5);

  static String _two(int v) => v < 10 ? '0$v' : '$v';

  static String studySecondsKey([DateTime? now]) {
    final n = now ?? DateTime.now();
    return '$studySecondsPrefix${n.year}-${_two(n.month)}-${_two(n.day)}';
  }

  Future<String?> get(String key) async {
    final db = await AppDatabase.open();
    final rows = await db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> set(String key, String value) async {
    final db = await AppDatabase.open();
    await db.insert(
      'settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<bool> getFlag(String key, {bool fallback = false}) async {
    final v = await get(key);
    if (v == null) return fallback;
    return v == '1' || v.toLowerCase() == 'true';
  }

  Future<void> setFlag(String key, bool value) => set(key, value ? '1' : '0');

  Future<bool> maskChinese() => getFlag(maskChineseKey);
  Future<void> setMaskChinese(bool value) => setFlag(maskChineseKey, value);

  Future<int> dailyTarget() async {
    final raw = int.tryParse(await get(dailyTargetKey) ?? '');
    return clampDailyTarget(raw ?? AppDefaults.dailyNewWordTarget);
  }

  /// 改每日目标，并同一事务清掉当天配额缓存。
  Future<void> setDailyTarget(int value) async {
    final db = await AppDatabase.open();
    await db.transaction((txn) async {
      await txn.insert(
        'settings',
        {'key': dailyTargetKey, 'value': '${clampDailyTarget(value)}'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete('settings', where: "key LIKE 'quota_%'");
    });
  }

  Future<bool> autoSpeak() => getFlag(autoSpeakKey, fallback: true);
  Future<void> setAutoSpeak(bool value) => setFlag(autoSpeakKey, value);

  /// 外观主题（默认日间 A 纸墨玻璃）。
  Future<ThemeMode> themeMode() async {
    final v = await get(themeModeKey);
    return v == 'dark' ? ThemeMode.dark : ThemeMode.light;
  }

  Future<void> setThemeMode(ThemeMode mode) =>
      set(themeModeKey, mode == ThemeMode.dark ? 'dark' : 'light');

  /// 默认学习模式（v0.15.0 默认主动回忆翻卡）。
  Future<StudyMode> studyMode() async {
    final v = await get(studyModeKey);
    return StudyMode.fromKey(v);
  }

  Future<void> setStudyMode(StudyMode mode) => set(studyModeKey, mode.key);

  /// 双队列配比：雅思核心默认 14，收藏本 Tier 1A 默认 6（合计 20）。
  Future<({int core, int fav})> dualQuota() async {
    final coreRaw = int.tryParse(await get(coreQuotaKey) ?? '');
    final favRaw = int.tryParse(await get(favQuotaKey) ?? '');
    return (
      core: clampQueueQuota(coreRaw ?? AppDefaults.defaultCoreQuota),
      fav: clampQueueQuota(favRaw ?? AppDefaults.defaultFavQuota),
    );
  }

  Future<void> setDualQuota({required int core, required int fav}) async {
    final db = await AppDatabase.open();
    final c = clampQueueQuota(core);
    final f = clampQueueQuota(fav);
    final sum = (c + f).clamp(0, AppDefaults.maxDailyNewWords);
    await db.transaction((txn) async {
      await txn.insert(
        'settings',
        {'key': coreQuotaKey, 'value': '$c'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'settings',
        {'key': favQuotaKey, 'value': '$f'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'settings',
        {'key': dailyTargetKey, 'value': '$sum'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete('settings', where: "key LIKE 'quota_%'");
    });
  }

  /// 主队列是否纳入 Tier 1B（默认关，只出 Tier 1A）。
  Future<bool> includeTier1B() => getFlag(includeTier1BKey, fallback: false);
  Future<void> setIncludeTier1B(bool value) async {
    final db = await AppDatabase.open();
    await db.transaction((txn) async {
      await txn.insert(
        'settings',
        {'key': includeTier1BKey, 'value': value ? '1' : '0'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete('settings', where: "key LIKE 'quota_%'");
    });
  }

  /// 纯听音盲测停顿秒数（1–5s，默认 2s）。
  Future<int> blindPauseSeconds() async {
    final raw = int.tryParse(await get(blindPauseKey) ?? '');
    return clampPauseSeconds(raw ?? 2);
  }

  Future<void> setBlindPauseSeconds(int seconds) =>
      set(blindPauseKey, '${clampPauseSeconds(seconds)}');

  /// 纯听音盲测分块口音（默认美音 en-US；手动切换、整组固定）。
  Future<BlindAccent> blindAccent() async {
    final raw = await get(blindAccentKey);
    return BlindAccent.fromKey(raw);
  }

  Future<void> setBlindAccent(BlindAccent accent) =>
      set(blindAccentKey, accent.localeTag);

  /// 当日已累计学习秒数（用于 20 分钟提醒 + 35 分钟硬熔断保护）。
  Future<int> dailyStudySeconds({DateTime? now}) async {
    final raw = int.tryParse(await get(studySecondsKey(now)) ?? '');
    return raw == null || raw < 0 ? 0 : raw;
  }

  /// 原子累加当日学习秒数（单事务防定时器与 dispose 并发丢秒），返回累加后的总秒数。
  Future<int> addStudySeconds(int deltaSeconds, {DateTime? now}) async {
    if (deltaSeconds <= 0) return dailyStudySeconds(now: now);
    final key = studySecondsKey(now);
    final db = await AppDatabase.open();
    return db.transaction((txn) async {
      final rows = await txn.query(
        'settings',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: [key],
        limit: 1,
      );
      final raw = rows.isEmpty ? null : int.tryParse((rows.first['value'] as String?) ?? '');
      final current = raw == null || raw < 0 ? 0 : raw;
      final next = current + deltaSeconds;
      await txn.insert(
        'settings',
        {'key': key, 'value': '$next'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return next;
    });
  }

  /// 词库里有多少条自加词。
  Future<int> addedCount() async {
    final db = await AppDatabase.open();
    final rows = await db.rawQuery(
      'SELECT COUNT(*) FROM user_added_words u WHERE NOT EXISTS '
      '(SELECT 1 FROM my_words m WHERE m.word_key = u.word_key)',
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }
}
