import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

/// 1,304 词精确分层中的一条元数据。
class IeltsTierItem {
  const IeltsTierItem({
    required this.wordKey,
    required this.displayWord,
    required this.tier,
    required this.batch,
    required this.order,
    required this.source,
    required this.phonetic,
    required this.meaning,
    this.headword = '',
    this.familyWords = const [],
    this.confusable = '',
  });

  final String wordKey;
  final String displayWord;

  /// `'1A'` / `'1B'` / `'2'` / `'3'`
  final String tier;

  /// `'top300'` / `'core301'` / `'solid601'` / `'advanced'` / `'attached'` / `'archive'`
  final String batch;

  final int order;

  /// `'820'` / `'484'`
  final String source;

  final String phonetic;
  final String meaning;

  /// Tier 2 挂靠主词（小写归一化）。
  final String headword;

  /// 附带同族词列表。
  final List<String> familyWords;

  /// 易混提醒词（不含「易混:」前缀）。
  final String confusable;

  String get tierDisplay => IeltsTierBank.tierLabel(tier);
  String get batchDisplay => IeltsTierBank.batchLabel(batch);

  factory IeltsTierItem.fromJson(Map<String, dynamic> m) {
    final w = (m['w'] as String? ?? '').trim().toLowerCase();
    final dw = (m['dw'] as String? ?? '').trim();
    final rawFam = m['f'];
    return IeltsTierItem(
      wordKey: w,
      displayWord: dw.isEmpty ? w : dw,
      tier: (m['t'] as String? ?? '1A').trim(),
      batch: (m['b'] as String? ?? 'top300').trim(),
      order: (m['o'] as num?)?.toInt() ?? 0,
      source: (m['src'] as String? ?? '820').trim(),
      phonetic: (m['ph'] as String? ?? '').trim(),
      meaning: (m['m'] as String? ?? '').trim(),
      headword: (m['h'] as String? ?? '').trim().toLowerCase(),
      familyWords: rawFam is List
          ? rawFam.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
          : const [],
      confusable: (m['c'] as String? ?? '').trim(),
    );
  }
}

/// 1,304 词精确分层只读资源库（`assets/data/ielts_tiers.json`）。
class IeltsTierBank {
  IeltsTierBank._();

  static const String assetPath = 'assets/data/ielts_tiers.json';

  static List<IeltsTierItem>? _items;
  static Map<String, IeltsTierItem>? _byKey;
  static Map<String, List<IeltsTierItem>>? _attached;
  static bool _loaded = false;

  static String tierLabel(String tier) => switch (tier) {
        '1A' => 'Tier 1A',
        '1B' => 'Tier 1B',
        '2' => 'Tier 2 挂靠',
        '3' => 'Tier 3 冷存档',
        _ => tier,
      };

  static String batchLabel(String batch) => switch (batch) {
        'top300' => 'Top300',
        'core301' => '核心301-600',
        'solid601' => '稳固601+',
        'advanced' => '进阶拓展',
        'attached' => '挂靠主卡',
        'archive' => '冷存档',
        _ => batch,
      };

  /// 从 assets 懒加载（失败静默返回空表，不阻断页面）。
  static Future<void> ensureLoaded() async {
    if (_loaded) return;
    try {
      final raw = await rootBundle.loadString(assetPath);
      _parse(raw);
    } catch (_) {
      _items = const [];
      _byKey = const {};
      _attached = const {};
    } finally {
      _loaded = true;
    }
  }

  /// 测试注入 JSON 字符串。
  @visibleForTesting
  static void debugLoadFromJson(String raw) {
    _parse(raw);
    _loaded = true;
  }

  @visibleForTesting
  static void debugReset() {
    _items = null;
    _byKey = null;
    _attached = null;
    _loaded = false;
  }

  static void _parse(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      _items = const [];
      _byKey = const {};
      _attached = const {};
      return;
    }
    final list = <IeltsTierItem>[];
    final map = <String, IeltsTierItem>{};
    final att = <String, List<IeltsTierItem>>{};
    for (final rawItem in decoded) {
      if (rawItem is! Map<String, dynamic>) continue;
      final item = IeltsTierItem.fromJson(rawItem);
      if (item.wordKey.isEmpty) continue;
      list.add(item);
      map[item.wordKey] = item;
      if (item.tier == '2' && item.headword.isNotEmpty) {
        att.putIfAbsent(item.headword, () => <IeltsTierItem>[]).add(item);
      }
    }
    _items = list;
    _byKey = map;
    _attached = att;
  }

  static List<IeltsTierItem> get all => _items ?? const [];

  static IeltsTierItem? forWord(String wordKey) =>
      _byKey?[wordKey.trim().toLowerCase()];

  static List<IeltsTierItem> attachedTo(String headword) =>
      _attached?[headword.trim().toLowerCase()] ?? const [];

  static int countByTier(String tier) =>
      all.where((e) => e.tier == tier).length;
}
