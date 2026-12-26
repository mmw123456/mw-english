/// 应用级默认值。
///
/// 可被设置页覆盖的值存进 `mw_english.db` 的 `settings` 表，运行时读设置。
class AppDefaults {
  const AppDefaults._();

  /// 每日新词目标默认值（传统兼容口径 30；v0.15.0 双队列默认 14+6=20）。
  static const int dailyNewWordTarget = 30;

  /// 每日新词目标的可调范围。
  static const int minDailyNewWords = 10;
  static const int maxDailyNewWords = 50;

  /// 双队列默认每日配比（v0.15.0）：雅思核心 Tier 1A 14 + 收藏本 Tier 1A 6 = 20。
  static const int defaultCoreQuota = 14;
  static const int defaultFavQuota = 6;

  /// 每日待复习上限。
  static const int dailyReviewCap = 150;

  /// Leitner 七箱的间隔天数（箱位 0 = 新词，1–6 = 已学，6 为已掌握；
  /// v0.15.0 起用作 `leitner_box` → FSRS 初始 stability 迁移表及七档展示口径）。
  static const List<int> boxIntervals = [0, 1, 2, 4, 7, 15, 30];

  /// 熟词保护（保留给历史 Leitner 测试兼容）。
  static const int protectedBox = 4;
  static const int protectedFloorBox = 3;
  static const int newWordStreakToPromote = 3;

  /// 断档判定。
  static const int lapseHalfQuotaDays = 3;
  static const int lapseSpreadQuotaDays = 7;

  /// FSRS 逾期阻尼上限（v0.15.0）：逾期 > 7 天按 7 天重排。
  static const int overdueDampingDays = 7;

  /// 每日学习温和提醒阈值（v0.15.0）：满 20 分钟提示可收尾，不锁新词。
  static const int sessionSoftRemindMinutes = 20;

  /// 每日学习硬熔断阈值（v0.15.0）：累计满 35 分钟新词配额归零。
  static const int sessionMeltdownMinutes = 35;
}
