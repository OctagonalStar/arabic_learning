// 词根模型：词根卡身份、词根释义推导与同根词分组。
//
// 纯函数 + 不可变数据，不依赖 `services/`（词库索引在
// `services/search.dart` 的 `RootIndex` 里，这里只管数据本身）。

import 'package:arabic_learning/core/extensions.dart' show StringExtensions;
import 'package:arabic_learning/models/dict.dart' show WordItem;
import 'package:flutter/foundation.dart' show immutable;

/// 发音符号与连接符（与 `search.dart` 的 `_rootDiacriticsRegExp` 同集合）。
final RegExp _rootDiacriticsRegExp = RegExp(r'[\u064B-\u065F\u0640\u0670\u06D6-\u06ED]');

/// 词根字母是否以无间隔形式展示（学习设置项）。
///
/// 只影响展示文本，不参与 [RootEntry.key] 与根卡身份；切换后需重建 [RootIndex]。
bool compactRootDisplay = false;

/// 52 位哈希空间（2^26），两段拼起来刚好落在 Web 端可精确表示的范围内。
const int _rootHashMod = 0x4000000;

/// 词根卡在 FSRS 里的 `cardId`。
///
/// 词根是字符串而 `Card.cardId` 是 int：这里对归一化词根键取哈希后**映射到负数**，
/// 与单词 id（非负下标）天然不冲突；且身份只由词根内容决定，词库重排 / 压缩后
/// 根卡的复习进度不会错位。
///
/// 实现只做 2^26 以内的乘加取模：Web 端 int 实为 double，位运算会被截成 32 位、
/// 大于 2^53 的乘法会丢精度，用位运算会让各平台算出不同的 id。
int rootCardId(String key) {
  if (key.isEmpty) return -1;
  int hi = 0;
  int lo = 5381;
  for (final int unit in key.codeUnits) {
    hi = (hi * 131 + unit) % _rootHashMod;
    lo = (lo * 65599 + unit) % _rootHashMod;
  }
  return -(hi * _rootHashMod + lo + 1);
}

/// 同一个词根的聚合视图：词根卡的一等公民形态。
@immutable
class RootEntry {
  /// 归一化词根键（`wordRoot` 的输出），FSRS 根卡身份与收藏键都用它。
  final String key;

  /// 展示用词根字母（保留原词库里的空格分隔形式）。
  final String display;

  /// 词根释义：同根最简词形的释义 + 公共义项，见 [deriveRootMeaning]。
  final String meaning;

  /// 同根词，按「最简形式优先」排序，第一个即 [simplest]。
  final List<WordItem> words;

  const RootEntry({
    required this.key,
    required this.display,
    required this.meaning,
    required this.words,
  });

  int get cardId => rootCardId(key);

  int get syllableCount => words.length;

  WordItem get simplest => words.first;

  Iterable<int> get wordIds => words.map((WordItem word) => word.id);

  @override
  String toString() => 'RootEntry($key, ${words.length} words)';
}

/// 把同根词聚合成 [RootEntry]；空列表返回 null。
///
/// [display] 取出现次数最多的原始词根写法（同票取先出现者）。
RootEntry? buildRootEntry(String key, List<WordItem> words) {
  if (key.isEmpty || words.isEmpty) return null;
  final List<WordItem> ordered = simplestFirst(words);
  final String voted = _mostCommonRootText(ordered);
  final String display = voted.isEmpty ? key : voted;
  return RootEntry(
    key: key,
    display: compactRootDisplay ? display.replaceAll(' ', '') : display,
    meaning: deriveRootMeaning(ordered),
    words: List<WordItem>.unmodifiable(ordered),
  );
}

/// 词形由简到繁：阿语字母（去掉发音符号与扩展部分）最少 → 释义最短 → id 最小。
List<WordItem> simplestFirst(Iterable<WordItem> words) {
  final List<WordItem> ordered = words.toList();
  ordered.sort((WordItem a, WordItem b) {
    final int byLength = _letterCount(a.arabic).compareTo(_letterCount(b.arabic));
    if (byLength != 0) return byLength;
    final int byMeaning = _cleanMeaning(a.chinese).length.compareTo(_cleanMeaning(b.chinese).length);
    if (byMeaning != 0) return byMeaning;
    return a.id.compareTo(b.id);
  });
  return ordered;
}

/// 词根释义 = 最简词形的释义 + 出现在 ≥2 个同根词里的公共义项。
///
/// 交集为空时只用最简词形的释义（这正是用户要的「最大交集；最简形式」，
/// 交集无法判定时不做臆测）。公共义项最多补 3 条，避免卡面被撑爆。
String deriveRootMeaning(List<WordItem> words) {
  if (words.isEmpty) return '';
  final List<WordItem> ordered = simplestFirst(words);
  final String base = _cleanMeaning(ordered.first.chinese);
  if (words.length < 2) return base;

  // 按词统计（同一词条内重复出现只算一次），保留首次出现顺序。
  final Map<String, int> counts = <String, int>{};
  for (final WordItem word in ordered) {
    for (final String token in _meaningTokens(word.chinese)) {
      counts[token] = (counts[token] ?? 0) + 1;
    }
  }
  final List<String> extras = <String>[];
  counts.forEach((String token, int count) {
    if (extras.length >= 3) return;
    if (count < 2 || token.length < 2 || base.contains(token)) return;
    extras.add(token);
  });
  if (extras.isEmpty) return base;
  return '$base、${extras.join('、')}';
}

/// 中文释义切成最小义项（中文标点、括号与空白都当分隔符）。
final RegExp _meaningSplitRegExp = RegExp(r'[，,、；;／/（）()\s]+');

Iterable<String> _meaningTokens(String chinese) {
  return chinese
      .split(_meaningSplitRegExp)
      .map(_cleanMeaning)
      .where((String token) => token.isNotEmpty)
      .toSet();
}

String _cleanMeaning(String text) {
  return text
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll(RegExp(r'^[，,、；;。．.\s]+|[，,、；;。．.\s]+$'), '');
}

/// 阿语字母数：去掉发音符号 / 括号 / 斜杠后缀 / 空白后再计数。
int _letterCount(String arabic) {
  return arabic.removeAracicExtensionPart().replaceAll(RegExp(r'\s+'), '').length;
}

/// 词根展示文本：只去发音符号、把连续空白压成单个空格。
///
/// **不能用 `removeAracicExtensionPart`**：它把独立的 ج / م 当复数标记截断，
/// 空格分隔的词根 `ع ل م` 会变成 `ع ل`。
String _mostCommonRootText(List<WordItem> words) {
  final Map<String, int> votes = <String, int>{};
  for (final WordItem word in words) {
    final String text = word.root
        .replaceAll(_rootDiacriticsRegExp, '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.isEmpty) continue;
    votes[text] = (votes[text] ?? 0) + 1;
  }
  String display = '';
  int best = 0;
  votes.forEach((String text, int count) {
    if (count > best) {
      display = text;
      best = count;
    }
  });
  return display;
}