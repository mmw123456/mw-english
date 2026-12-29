import 'dart:math';

/// 一个中文义项的短形式：取第一条有效行、第一个分句，去掉域标签与词性前缀，最长 26 字。
///
/// 卡片上一次要并排四条，太长的释义读起来费劲；详情页与主动回忆翻面另有一套完整展示。
/// 选项上一律去掉 `[化]` `v.` `phr.` `link-v.` `（读作/…/）` 这些前缀与注解：
/// 正确项来自单词本 PDF、干扰项来自 ECDICT，两边写法不一致，留着会泄露来源。
String shortGloss(String raw) {
  final lines = raw
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) return '';
  for (final line in lines) {
    final cut = line.split(RegExp(r'[；;]')).first.trim();
    final text = cleanOption(cut.isEmpty ? line : cut);
    if (text.isNotEmpty) {
      return text.length > 26 ? '${text.substring(0, 26)}…' : text;
    }
  }
  final fallback = lines.first;
  return fallback.length > 26 ? '${fallback.substring(0, 26)}…' : fallback;
}

/// 领域标签，如 `[化]` `[医][计]`。
final RegExp _domainTag = RegExp(r'^\[[^\]]{0,6}\]\s*');

/// 释义里的词性前缀：`n.` `v.` `vt.` `vi.` `adj.` `a.` `phr.` `link-v.` `modal-v.` …
final RegExp _posPrefix = RegExp(
  r'^(link-v|modal-v|phr|n|v|vt|vi|adj|a|ad|adv|prep|conj|pron|num|art|int|aux)\s*\.\s*',
  caseSensitive: false,
);

/// 括号里的发音提示或纯拉丁注解（如 `（读作/ˈɪnsʌlt/）`、`（the Orient）`），防四选一泄答案。
final RegExp _pronHint = RegExp(
  r'[（(]\s*(?:读作[^）)]*|[A-Za-z][A-Za-z\s\-\.\x27/ˈˌːəɪʊɔæɑɒɜʌŋθðʃʒ]*)\s*[）)]',
);

/// 去掉域标签、词性前缀与注音括号，留下「义项本身」。
String cleanOption(String raw) {
  var text = raw.trim();
  while (_domainTag.hasMatch(text)) {
    text = text.replaceFirst(_domainTag, '');
  }
  text = text.replaceFirst(_posPrefix, '');
  text = text.replaceAll(_pronHint, '');
  text = text.replaceAll(RegExp(r'\s{2,}'), ' ').replaceAll(RegExp(r'[…]+$'), '');
  return text.trim();
}

/// 主动回忆翻面用的完整常用释义：常用词性在前、领域标签行（`[计]`/`[医]`）后置；
/// 旧 PDF 截断或过短漏义（如 `concrete` 漏「混凝土」、`resort` 漏「度假胜地」）时自动用 ECDICT 补全。
String buildRichMeaning({
  required String pdf,
  required String ecdict,
  bool pdfTruncated = false,
}) {
  final p = pdf.trim();
  final e = ecdict.trim();
  if (p.isEmpty && e.isEmpty) return '';
  if (p.isEmpty) return _orderEcdictLines(e);
  if (e.isEmpty) return p;

  final isTrunc = pdfTruncated || p.contains('…') || p.endsWith('...');
  final ecLines = _splitMeaningLines(e);
  final coreEcLines = ecLines.where((l) => !_domainTag.hasMatch(l)).toList();
  final domainEcLines = ecLines.where((l) => _domainTag.hasMatch(l)).toList();
  final orderedEc = [...coreEcLines, ...domainEcLines];

  if (isTrunc || (p.length < 14 && coreEcLines.length >= 2)) {
    return orderedEc.take(4).join('\n');
  }

  final pdfPos = _extractPosSet(p);
  final extras = <String>[];
  for (final line in coreEcLines) {
    final m = _posPrefix.firstMatch(line);
    if (m == null) continue;
    final normPos = _normPos(m.group(1) ?? '');
    if (normPos.isNotEmpty && !pdfPos.contains(normPos)) {
      extras.add(line);
      pdfPos.add(normPos);
    }
    if (extras.length >= 2) break;
  }
  if (extras.isEmpty) return p;
  return '$p\n${extras.join('\n')}';
}

List<String> _splitMeaningLines(String raw) => raw
    .replaceAll(r'\n', '\n')
    .split('\n')
    .map((l) => l.trim())
    .where((l) => l.isNotEmpty)
    .toList();

String _orderEcdictLines(String raw) {
  final lines = _splitMeaningLines(raw);
  final core = lines.where((l) => !_domainTag.hasMatch(l)).toList();
  final domain = lines.where((l) => _domainTag.hasMatch(l)).toList();
  return [...core, ...domain].take(4).join('\n');
}

Set<String> _extractPosSet(String s) {
  final out = <String>{};
  for (final m in RegExp(
    r'(?:^|[；;\s/])(link-v|modal-v|phr|n|v|vt|vi|adj|a|ad|adv|prep|conj|pron|num|art|int|aux)\s*\.',
    caseSensitive: false,
  ).allMatches(s)) {
    final n = _normPos(m.group(1) ?? '');
    if (n.isNotEmpty) out.add(n);
  }
  return out;
}

String _normPos(String raw) {
  final t = raw.toLowerCase();
  return switch (t) {
    'a' => 'adj',
    'ad' => 'adv',
    'vt' || 'vi' => 'v',
    _ => t,
  };
}

/// 比较释义时忽略的字符：标点、空白、括号、省略号。
final RegExp _noise = RegExp(r'[\s,，、.。·…（）()\[\]【】/／]');

/// 释义里带拉丁字母，多半是「xx 的过去式」「n. 牛( Bos taurus )」这类，
/// 放在选项里等于把答案写出来了，直接不要。
final RegExp _latin = RegExp('[A-Za-z]');

/// 把一条释义拆成若干「核心义项」：按逗号顿号切开，去词性前缀和标点。
List<String> _cores(String text) {
  final out = <String>[];
  for (final seg in text.split(RegExp(r'[,，、；;]'))) {
    final core = seg.replaceFirst(_posPrefix, '').replaceAll(_noise, '');
    if (core.isNotEmpty) out.add(core);
  }
  return out;
}

/// 两条释义是否说的是同一件事（任一段互相包含即算）。
bool _overlaps(String a, String b) {
  for (final x in _cores(a)) {
    for (final y in _cores(b)) {
      if (x.contains(y) || y.contains(x)) return true;
    }
  }
  return false;
}

/// 四选一的选项集合。
class ChoiceOptions {
  const ChoiceOptions({required this.options, required this.answerIndex});

  final List<String> options;
  final int answerIndex;

  static ChoiceOptions? build({
    required String correct,
    required Iterable<String> nearMeanings,
    required Iterable<String> fallbackMeanings,
    required Random rng,
    int size = 4,
  }) {
    final target = correct.trim();
    if (target.isEmpty || size < 2) return null;

    final picked = <String>[];
    final used = <String>{target};

    void take(Iterable<String> source) {
      for (final raw in source) {
        if (picked.length >= size - 1) return;
        final text = raw.trim();
        if (text.isEmpty) continue;
        if (_latin.hasMatch(text)) continue;
        if (_overlaps(target, text)) continue;
        if (!used.add(text)) continue;
        picked.add(text);
      }
    }

    take(nearMeanings);
    take(fallbackMeanings);
    if (picked.length < size - 1) return null;

    final options = <String>[...picked, target]..shuffle(rng);
    return ChoiceOptions(options: options, answerIndex: options.indexOf(target));
  }
}
