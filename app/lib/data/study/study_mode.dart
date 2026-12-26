/// 学习模式（v0.15.0）。
///
/// - [recall]：主动回忆翻卡（默认主模式，无选项，4 档 FSRS 自评）
/// - [choice]：四选一（保留为副练习）
enum StudyMode {
  recall('recall', '主动回忆翻卡'),
  choice('choice', '四选一');

  const StudyMode(this.key, this.label);

  final String key;
  final String label;

  static StudyMode fromKey(String? raw) =>
      raw == 'choice' ? StudyMode.choice : StudyMode.recall;
}

/// 纯听音盲测分块口音（Blocked Accent，v0.15.0）。
///
/// 单轮整组固定 1 种口音，手动切换、换组再换；**禁用逐题随机切换**。
enum BlindAccent {
  us('en-US', '美音'),
  uk('en-GB', '英音');

  const BlindAccent(this.localeTag, this.label);

  final String localeTag;
  final String label;

  static BlindAccent fromKey(String? raw) =>
      raw == 'en-GB' || raw == 'uk' ? BlindAccent.uk : BlindAccent.us;
}

/// 20 分钟温和提醒判定（纯函数，单测直测）：达到温和提醒但尚未触发硬熔断。
bool isSessionSoftReminded({
  required int elapsedSeconds,
  required int remindMinutes,
  required int meltdownMinutes,
}) =>
    elapsedSeconds >= remindMinutes * 60 &&
    elapsedSeconds < meltdownMinutes * 60;

/// 35 分钟硬熔断判定结果（纯函数，单测直测）。
bool isSessionMeltedDown({
  required int elapsedSeconds,
  required int limitMinutes,
}) =>
    elapsedSeconds >= limitMinutes * 60;

/// 双队列配比装配（纯函数，单测直测）。
///
/// 从 [core]（雅思核心 Tier 1A）和 [favorites]（收藏本）中按
/// [coreQuota] + [favQuota] 配比挑选并交错排布，总额不超过 [totalLimit]；
/// 任一队列余量不足时，自动由另一队列补齐。
List<T> mixDualQueues<T>({
  required List<T> core,
  required List<T> favorites,
  required int coreQuota,
  required int favQuota,
  required String Function(T) keyOf,
  int? totalLimit,
}) {
  final cap = totalLimit ?? (coreQuota + favQuota);
  if (cap <= 0) return const [];

  final picked = <T>[];
  final seen = <String>{};

  final coreChosen = <T>[];
  for (final item in core) {
    if (coreChosen.length >= coreQuota) break;
    final k = keyOf(item);
    if (seen.add(k)) coreChosen.add(item);
  }

  final favChosen = <T>[];
  for (final item in favorites) {
    if (favChosen.length >= favQuota) break;
    final k = keyOf(item);
    if (seen.add(k)) favChosen.add(item);
  }

  // 一方不够，另一方补齐。
  var total = coreChosen.length + favChosen.length;
  if (total < cap) {
    for (final item in core) {
      if (total >= cap) break;
      final k = keyOf(item);
      if (seen.add(k)) {
        coreChosen.add(item);
        total++;
      }
    }
  }
  if (total < cap) {
    for (final item in favorites) {
      if (total >= cap) break;
      final k = keyOf(item);
      if (seen.add(k)) {
        favChosen.add(item);
        total++;
      }
    }
  }

  // 按 roughly 2~3 个核心插 1 个收藏交错排布，避免同一词本连续单调。
  var ci = 0;
  var fi = 0;
  while (picked.length < cap && (ci < coreChosen.length || fi < favChosen.length)) {
    for (var k = 0; k < 3 && ci < coreChosen.length && picked.length < cap; k++) {
      picked.add(coreChosen[ci++]);
    }
    if (fi < favChosen.length && picked.length < cap) {
      picked.add(favChosen[fi++]);
    }
  }

  return picked;
}
