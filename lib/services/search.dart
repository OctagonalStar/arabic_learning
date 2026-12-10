// 词汇检索与词干分析服务（原 lib/funcs/utili.dart 拆分）。
// 包含 BK-Tree、阿拉伯语词干提取、易混词分级与 BKSearch 索引。

import 'dart:math';

import 'package:arabic_learning/core/extensions.dart' show StringExtensions;
import 'package:arabic_learning/models/dict.dart' show WordItem;
import 'package:arabic_learning/models/root.dart' show RootEntry, buildRootEntry;
import 'package:flutter/foundation.dart' show immutable;
import 'package:logging/logging.dart';

/// 内部极简 BK-Tree 节点。
class _BKNode {
  final String key;
  final Map<int, _BKNode> children = {};
  _BKNode(this.key);
}

/// 内部极简 BK-Tree 实现。
///
/// 替代第三方 `bk_tree` 包：该包在每次插入时以 INFO 级**无条件**打印
/// `constructTree`（不受其 `verbose` 控制），且初始化时会全局设置
/// `Logger.root.level = ALL` 并挂上 `print` 监听器；万级词库下会打印数万行
/// 日志并拖慢构建。这里仅实现所需的「构建 + 容差搜索」，无任何日志副作用。
class _SimpleBKTree {
  final int Function(String, String) _distance;
  final List<_BKNode> _nodes = [];

  _SimpleBKTree(Iterable<String> keys, this._distance) {
    // 打乱插入顺序可显著平衡 BK-Tree（搜索结果为精确集合，与树形无关）
    final List<String> ordered = keys.toList()..shuffle(Random(0));
    for(final String key in ordered) {
      _add(key);
    }
  }

  void _add(String key) {
    final _BKNode node = _BKNode(key);
    _nodes.add(node);
    if(_nodes.length == 1) return;
    _BKNode current = _nodes.first;
    while(true) {
      final int d = _distance(current.key, key);
      final _BKNode? child = current.children[d];
      if(child == null) {
        current.children[d] = node;
        return;
      }
      current = child;
    }
  }

  /// 返回与 [query] 编辑距离不超过 [tolerance] 的所有已存 key
  List<String> search(String query, int tolerance) {
    if(_nodes.isEmpty) return const <String>[];
    final List<String> out = <String>[];
    final List<_BKNode> stack = <_BKNode>[_nodes.first];
    while(stack.isNotEmpty) {
      final _BKNode node = stack.removeLast();
      final int d = _distance(node.key, query);
      if(d <= tolerance) out.add(node.key);
      final int lo = d - tolerance < 0 ? 0 : d - tolerance;
      final int hi = d + tolerance;
      for(int i = lo; i <= hi; i++) {
        final _BKNode? child = node.children[i];
        if(child != null) stack.add(child);
      }
    }
    return out;
  }
}

/// 词形归一化用的预编译正则（`ArabicStemmer.normalize` / `wordRoot` 等热路径）。
final RegExp _alefVariantsRegExp = RegExp(r'[أإآ]');
final RegExp _whitespaceRunRegExp = RegExp(r'\s+');

/// 词根标注里允许出现的符号：发音符号、超长连接符、上标阿列夫、古兰经标记。
final RegExp _rootDiacriticsRegExp =
    RegExp(r'[\u064B-\u065F\u0640\u0670\u06D6-\u06ED]');

/// 简单的词性枚举，用于区分词汇类别
enum ArabicPOS {
  verb,   // 动词
  noun,   // 名词（包括形容词、分词、动名词）
  unknown // 无法判断（如太短或未匹配到模式）
}

class AnalysisResult {
  /// 提取出的三字母词根。
  final String root;
  /// 匹配到的构词法模式名称。
  final String patternName;
  /// 词性标记
  final ArabicPOS pos;

  AnalysisResult(this.root, this.patternName, this.pos);
}

/// 内部辅助类，用于定义一个构词法模式。
class _RootPattern {
  /// 模式的名称，如 "Form X (Past)"。
  final String name; 
  /// 用于匹配的正则表达式。
  final RegExp regex;
  /// 捕获组索引，定义了词根字母 (R1, R2, R3) 在正则匹配中的位置。
  final List<int> groups; 
  /// 该模式对应的词性
  final ArabicPOS pos;

  // ignore: unused_element_parameter
  _RootPattern(this.name, String pattern, this.pos, {this.groups = const [1, 2, 3]})
      : regex = RegExp(pattern);
}

/// 一个基于构词法模式的阿拉伯语词根提取器 (Stemmer)。
///
/// 该类通过一个预定义的模式库来识别单词的构词形式，并从中提取出标准的三字母词根。
/// 这对于判断不同派生词之间的相似性至关重要。
class ArabicStemmer {
  // 2. 定义模式库 (优先级：长/特异性 -> 短/通用性)
  static final List<_RootPattern> _patterns = [
    // --- Form X (استفعل) ---
    _RootPattern("Form X (Past)", r'^است(.)(.)(.)$', ArabicPOS.verb), 
    _RootPattern("Form X (Present)", r'^يست(.)(.)(.)$', ArabicPOS.verb), 
    _RootPattern("Form X (Participle)", r'^مست(.)(.)(.)$', ArabicPOS.noun),
    
    // --- [新增] Instrumental (Mif'aal - مفعال) ---
    // e.g., Miftah (مفتاح) -> F-T-H
    // 正则：Meem + R1 + R2 + Alef + R3
    _RootPattern("Instrumental (Mif'aal)", r'^م(.)(.)ا(.)$', ArabicPOS.noun),

    // --- Form I Passive (مفعول) ---
    // e.g., Maktub (مكتوب)
    // 正则：Meem + R1 + R2 + Waw + R3。R2 不许是 ا：مقاول 是 مفاعل（R2 应是 و），
    // 套成 مفعول 会得到 «ق ا ل»。R1 可以是的 ا：مأثور / مأخوذ 的首母是 همزة，被折叠成 ا。
    _RootPattern("Form I (Passive)", r'^م(.)([^ا])و(.)$', ArabicPOS.noun), 

    // --- Form VII (انفعل) ---
    _RootPattern("Form VII (Past)", r'^ان(.)(.)(.)$', ArabicPOS.verb), 
    _RootPattern("Form VII (Present)", r'^ين(.)(.)(.)$', ArabicPOS.verb),
    _RootPattern("Form VII (Participle)", r'^من(.)(.)(.)$', ArabicPOS.noun), 

    // --- Form VIII (افتعل) ---
    _RootPattern("Form VIII (Past)", r'^ا(.)ت(.)(.)$', ArabicPOS.verb), 
    _RootPattern("Form VIII (Present)", r'^ي(.)ت(.)(.)$', ArabicPOS.verb), 
    _RootPattern("Form VIII (Participle)", r'^م(.)ت(.)(.)$', ArabicPOS.noun), 

    // --- Form VI (تفاعل) ---
    _RootPattern("Form VI (Past)", r'^ت(.)ا(.)(.)$', ArabicPOS.verb), 
    _RootPattern("Form VI (Present)", r'^يت(.)ا(.)(.)$', ArabicPOS.verb), 
    _RootPattern("Form VI (Participle)", r'^مت(.)ا(.)(.)$', ArabicPOS.noun), 

    // --- Form III (فاعل) ---
    _RootPattern("Form III/I-Active", r'^(.)ا(.)(.)$', ArabicPOS.noun), // 这里的 Active Participle 往往作名词用，但也可能是动词过去式，暂定名词
    _RootPattern("Form III (Present)", r'^ي(.)ا(.)(.)$', ArabicPOS.verb), 
    _RootPattern("Form III (Participle)", r'^م(.)ا(.)(.)$', ArabicPOS.noun), 

    // --- Form V (تفعّل) ---
    _RootPattern("Form V (Past)", r'^ت(.)(.)(.)$', ArabicPOS.verb), 
    _RootPattern("Form V (Present)", r'^يت(.)(.)(.)$', ArabicPOS.verb),
    _RootPattern("Form V (Participle)", r'^مت(.)(.)(.)$', ArabicPOS.noun),

    // --- Masdar Form II/V (Taf'aal) ---
    _RootPattern("Masdar (Taf'aal)", r'^ت(.)(.)ا(.)$', ArabicPOS.noun), 

    // --- [新增] Elative/Comparative (Af'al - أفعل) ---
    // e.g., Akbar (أكبر) -> K-B-R
    // 归一化后为: Alef + R1 + R2 + R3
    // 注意：这也涵盖了 Form IV Past (Af'ala - أكرم)
    _RootPattern("Comparative (Af'al)", r'^ا(.)(.)(.)$', ArabicPOS.noun), 

    // --- [新增] Elative Fem (Fu'la - فعلى) ---
    // e.g., Kubra (كبرى) -> K-B-R
    // 归一化后：R1 + R2 + R3 + Alef (from Yaa/Alif Maqsura)
    // 必须是4个字母，以Alef结尾
    _RootPattern("Comparative Fem (Fu'la)", r'^(.)(.)(.)ا$', ArabicPOS.noun),

    // --- فَعال / فِعال（كتاب、سلام、جهاد）：以 ا 作 R3 的 4 字母词式 ---
    // 必须放在 Form III（第二位是 ا）之后，否则会抢走 فاعل 的匹配。
    _RootPattern("Fa'aal (فَعال)", r'^(.)(.)ا(.)$', ArabicPOS.noun),

    // --- 词根字母以 ش 为 R3 的 Masdar：تَفْعِيل（تدريس → د ر س）---
    _RootPattern("Masdar (Taf'eel)", r'^ت(.)(.)ي(.)$', ArabicPOS.noun),

    // --- Form IV (Participle) ---
    _RootPattern("Form IV (Participle)", r'^م(.)(.)(.)$', ArabicPOS.noun), 
    
    // --- Default Form I Present (Yaf'alu) ---
    _RootPattern("Form I (Present)", r'^ي(.)(.)(.)$', ArabicPOS.verb),

    // 以下三条必须排在 `ي` 开头动词之后，否则 `يقول` 会被当成 فَعُول。
    // --- فَعِيل（بخيل / جديد / بعيد）：R2 与 R3 之间的 ي 是词式标志 ---
    _RootPattern("Fa'eel (فَعِيل)", r'^(.)(.)ي(.)$', ArabicPOS.noun),

    // --- فَعُول（علوم / دخول / جدول）---
    _RootPattern("Fa'ool (فَعُول)", r'^(.)(.)و(.)$', ArabicPOS.noun),

    // --- نِسبة（بحري / جبلي / ثوري）：词尾 ي 是派生后缀 ---
    _RootPattern("Nisba (نسبة)", r'^(.)(.)(.)ي$', ArabicPOS.noun),
  ];

  /// 对输入的阿拉伯语单词进行预处理和规范化。
  String normalize(String text) {
    if (text.isEmpty) return "";
    // 移除额外部分
    String res = text.removeAracicExtensionPart();
    // 统一不同形式的 Alef
    res = res.replaceAll(_alefVariantsRegExp, 'ا');
    // 将 Alef Maqsura 统一为 Alef
    res = res.replaceAll('ى', 'ا');
    
    // 忽略所有 "ة" (Ta Marbuta)，直接删除
    // 之前是替换为 'ه'，现在按照需求删除，以便处理如 'مكتبة' -> 'مكتب'
    res = res.replaceAll('ة', '');
    
    return res.trim();
  }

  /// 词尾「字母 + 叠音符」：符号顺序不固定（`مَدَّ` 里 fatha 就写在 shadda 前），
  /// 结尾还可能挂一个宾格 ألف（`جِدًّا`），所以用扫描而不是单个正则。
  static bool _isArabicMark(int code) =>
      (code >= 0x064B && code <= 0x065F) || code == 0x0670 || (code >= 0x06D6 && code <= 0x06ED);

  /// 分析单词，返回其词根和匹配的模式。
  ///
  /// 无法得到三母以上词根时 `root` 返回空串：`من`、`في` 这类虚词不该被当成
  /// 「一个字母的词根」参与同根分组。
  AnalysisResult analyze(String word) {
    final String stem = normalize(word);

    final AnalysisResult? matched = _matchPattern(stem);
    if (matched != null) return matched;

    // 词尾叠音符表示最后一个词根字母被并写（مَدَّ → مَد），补回来再试一次。
    final String geminated = _ungeminate(word);
    if (geminated.isNotEmpty) {
      final AnalysisResult? retried = _matchPattern(geminated);
      if (retried != null) return retried;
    }

    // 逐层剥离前后缀，**每剥一层都重试词式库**：معلومات → معلوم（被动分词）→ ع ل م。
    // 只在最后统一匹配会把 معلوم 一并剥成 علوم，得到四母假词根。
    final String base = geminated.isEmpty ? stem : geminated;
    final List<String> peeled = _peel(base);
    for (final String candidate in peeled) {
      final AnalysisResult? restripped = _matchPattern(candidate);
      if (restripped != null) return restripped;
    }

    final String stripped = peeled.isEmpty ? base : peeled.last;
    // 两母词干 + 叠音符＝شَدَّ 型重母：把 R2 补成 R3（جدّ → ج د د）。
    // 没有叠音符的两母词干（في / من / سنة）不猜，交给 Too Short。
    if (stripped.length == 2 && word.contains('\u0651')) {
      return AnalysisResult(
        stripped + stripped[1],
        "Doubled (مضعّف)",
        ArabicPOS.unknown,
      );
    }
    if (stripped.length < 3) return AnalysisResult('', "Too Short", ArabicPOS.unknown);
    // 词式库全部落空时剩下的只是剥离残留：五母以上基本是没剥干净的词组或外来词，
    // 当词根用会把无关词归到一起，不如按「无词根」处理（四母仍可能是真词根，保留）。
    if (stripped.length > 4) return AnalysisResult('', "Too Long", ArabicPOS.unknown);
    return AnalysisResult(stripped, "Fallback/Form I", ArabicPOS.unknown);
  }

  /// 按模式库提取词根；没有词式命中时返回 null。
  AnalysisResult? _matchPattern(String stem) {
    for (final _RootPattern pattern in _patterns) {
      final Match? match = pattern.regex.firstMatch(stem);
      if (match == null) continue;
      final String r1 = match.group(pattern.groups[0])!;
      final String r2 = match.group(pattern.groups[1])!;
      final String r3 = match.group(pattern.groups[2])!;
      return AnalysisResult(r1 + r2 + r3, pattern.name, pattern.pos);
    }
    return null;
  }

  /// 还原词尾叠音符吞掉的词根字母：`مَدَّ` → `مدد`、`يَمُدُّ` → `يمدد`。
  ///
  /// 词中叠音符属于 Form II/V 的重叠词式（`عَلَّمَ` 的 ل 不是词根字母），复制会
  /// 把四母词式算成五母，故只处理叠音符落在**最后一个字母**的情况。
  String _ungeminate(String word) {
    final String text = word.trim();
    // 去掉尾部符号后，末尾的 ألف 多半是宾格尾（جِدًّا），不当词根字母。
    int end = text.length;
    while (end > 0 && _isArabicMark(text.codeUnitAt(end - 1))) {
      end--;
    }
    // 以 ة 收尾的叠音符多半是 ـِيَّة / ـَّانِيَّة 这类派生重音（حساسيّة），
    // 不是重母词根；真正的重母（مدّة / جدّة）交给两母词干 + 叠音符那条规则。
    if (end > 0 && text.codeUnitAt(end - 1) == 0x0629) return '';
    bool caseAlef = false;
    if (end > 0 && text.codeUnitAt(end - 1) == 0x0627) {
      caseAlef = true;
      end--;
      while (end > 0 && _isArabicMark(text.codeUnitAt(end - 1))) {
        end--;
      }
    }
    int base = end - 1;
    while (base >= 0 && _isArabicMark(text.codeUnitAt(base))) {
      base--;
    }
    // 词尾的 ة 是阴性标志，不是词根字母：محبّة 的最后一个词根字母是 ب。
    if (base >= 0 && text.codeUnitAt(base) == 0x0629) {
      base--;
      while (base >= 0 && _isArabicMark(text.codeUnitAt(base))) {
        base--;
      }
    }
    if (base < 0) return '';
    bool geminated = false;
    for (int i = base + 1; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0651) {
        geminated = true;
        break;
      }
    }
    if (!geminated) return '';
    final String letter = normalize(String.fromCharCode(text.codeUnitAt(base)));
    if (letter.isEmpty) return '';
    String stem = normalize(text);
    if (caseAlef && stem.endsWith('ا')) stem = stem.substring(0, stem.length - 1);
    if (!stem.endsWith(letter)) return '';
    return '$stem$letter';
  }

  /// 提取单词的词根（仅返回词根字符串）。
  String extractRoot(String word) {
    return analyze(word).root;
  }

  /// 连词/介词 + 定冠词（وال / فال / بال / كال / لل / ال）。
  static final RegExp _leadingArticleRegExp = RegExp(r'^(?:[وفبكل])?(?:ال|لل)');

  /// 逐层剥离常见前后缀，返回每一层的结果（从少到多，最长剥到底）。
  ///
  /// 顺序很重要：先剥冠词与前缀，再剥复数 / 派生尾，**最后**才剥 م，否则
  /// `الكون` 会被 `ون` 尾巴剥成 `الك`、`معلومات` 会先被剥成 `علوم` 而错过被动分词词式。
  /// `analyze` 每拿到一层就重试词式库，命中即停。
  List<String> _peel(String stem) {
    final List<String> out = <String>[];
    String s = stem;
    void add(String value) {
      if (value.isEmpty || value == s) return;
      s = value;
      out.add(value);
    }

    // 1. 冠词与前缀（وال / بال / كال / فال / لل / ال，以及独立的 و / ف）
    if (s.length > 4) add(s.replaceFirst(_leadingArticleRegExp, ''));
    if (s.length > 3 && (s.startsWith('و') || s.startsWith('ف'))) add(s.substring(1));
    // 2. 复数/派生后缀
    if (s.length > 4) {
      if (s.endsWith('ات') || s.endsWith('ون') || s.endsWith('ين')) {
        add(s.substring(0, s.length - 2));
      } else if (s.endsWith('ي')) {
        add(s.substring(0, s.length - 1));
      }
    }
    // 3. مَفْعَل / مَفاعِل 的 م：放在最后，否则 معلومات 会先被剥成 علوم。
    if (s.length > 4 && s.startsWith('م')) add(s.substring(1));

    return out;
  }
}

/// 计算两个字符串之间的 Levenshtein 编辑距离。
///
/// 编辑距离指从一个字符串转换成另一个所需的最少单字符编辑（插入、删除或替换）次数。
int getLevenshtein(String s, String t) {
  if (s == t) return 0;
  if (s.isEmpty) return t.length;
  if (t.isEmpty) return s.length;

  List<int> v0 = List<int>.generate(t.length + 1, (i) => i);
  List<int> v1 = List<int>.generate(t.length + 1, (index) => 0);

  for (int i = 0; i < s.length; i++) {
    v1[0] = i + 1;
    for (int j = 0; j < t.length; j++) {
      int cost = (s[i] == t[j]) ? 0 : 1;
      v1[j + 1] = min(v1[j] + 1, min(v0[j + 1] + 1, v0[j] + cost));
    }
    for (int j = 0; j < t.length + 1; j++) {
      v0[j] = v1[j];
    }
  }
  return v1[t.length];
}

final _arabicStemmer = ArabicStemmer();

/// 是否允许用算法从词形推导词根（学习设置项，默认关闭）。
///
/// 只约束「词根索引 / 词根卡」：检索的易混词分级与用户输入的词根查询仍会推导，
/// 否则没有词根标注的词会失去同根召回。改动后必须重建 [RootIndex]。
bool rootDeriveFallback = false;

/// 获取单词用于相似度计算的词根。
///
/// 优先使用词库提供的 [WordItem.root]（只去发音符号与分隔空格、折叠 أإآ 与 ى、
/// 删除 ة）；为空时回退到 [ArabicStemmer] 从词形提取。
///
/// **不能走 `removeAracicExtensionPart`**：那里把独立的 `ج` / `م` 当复数标记，
/// 而词根字符串本身就是空格分隔的字母序列，`ع ل م` 会被截成 `ع ل`、`أ ج ر` 截成 `ا`。
/// **不足三母的标注一律不信**：真词根至少三母，两母标注只可能是虚词或脏数据，
/// 这种情况改用词形推导；推导也拿不到词根时返回空串（该词不进词根索引）。
String wordRoot(WordItem word) {
  final String provided = rootAnnotation(word);
  if (provided.length >= 3) return provided;
  return _arabicStemmer.extractRoot(word.arabic);
}

/// 词库给这个词标注的归一化词根（无标注或标注过短时为空串）。
String rootAnnotation(WordItem word) {
  final String provided = _normalizeRootText(word.root);
  return provided.length >= 3 ? provided : '';
}

/// 归一化词库给的词根文本：去掉发音符号与空白，折叠阿列夫变体，删除 ة。
String _normalizeRootText(String raw) => raw
    .replaceAll(_rootDiacriticsRegExp, '')
    .replaceAll(_alefVariantsRegExp, 'ا')
    .replaceAll('ى', 'ا')
    .replaceAll('ة', '')
    .replaceAll(_whitespaceRunRegExp, '')
    .trim();

/// 将用户输入归一化为词根键，用于精确词根匹配（去除发音符号/空白，统一阿列夫等）。
String normalizeRootKey(String input) {
  final String provided = _normalizeRootText(input);
  if (provided.length >= 3) return provided;
  return _arabicStemmer.extractRoot(input.replaceAll(_whitespaceRunRegExp, ''));
}

/// 将词库提供的词性字符串映射为[ArabicPOS]。
///
/// `Verbs` -> 动词，`Nominals` -> 名词，其余（含未提供）-> 未知。
ArabicPOS wordPos(WordItem word) {
  switch (word.pos) {
    case "Verbs":
      return ArabicPOS.verb;
    case "Nominals":
      return ArabicPOS.noun;
    default:
      return ArabicPOS.unknown;
  }
}

/// 混淆项的优先级等级
/// 1: 同根 + 同词性 (最高质量，考义项辨析)
/// 2: 近根 + 同词性 (考拼写辨析)
/// 3: 同根 + 异词性 (考词性辨析，难度较低)
/// 4: 近根 + 异/未知词性 (视觉干扰)
int _calculateTier(AnalysisResult target, AnalysisResult candidate) {
  int rootDist = getLevenshtein(target.root, candidate.root);

  // 1. 同根词 (Root Distance = 0)
  if (rootDist == 0) {
    if (target.pos == candidate.pos && target.pos != ArabicPOS.unknown) {
      return 1; // Tier 1: 同根同性
    }
    return 3; // Tier 3: 同根异性
  }

  // 2. 近根词 (Root Distance = 1)
  if (rootDist == 1) {
    if (target.pos == candidate.pos && target.pos != ArabicPOS.unknown) {
      return 2; // Tier 2: 近根同性
    }
    return 4; // Tier 4: 近根异性/未知
  }

  return 0; // 不相关
}

//基于BK-tree实现快速相似词搜索

class VocabularyOptimizer {
  _SimpleBKTree? _bkTree;
  final Map<String, Set<WordItem>> _rootToWordsMap = {}; 

  /// 初始化并构建优化器
  void build(List<WordItem> words) {
    _rootToWordsMap.clear();
    for (final word in words) {
      _addWordToMap(word);
    }
    if(_rootToWordsMap.isNotEmpty) {
      _bkTree = _SimpleBKTree(_rootToWordsMap.keys, getLevenshtein);
    }
  }

  void _addWordToMap(WordItem word) {
    final root = wordRoot(word);
    if (root.isEmpty) return;

    if (_rootToWordsMap.containsKey(root)) {
      _rootToWordsMap[root]!.add(word);
    } else {
      _rootToWordsMap[root] = {word};
    }
  }

  /// 查找与给定单词相似的所有单词
  List<WordItem> findSimilarWords(WordItem word, {int maxDistance = 1}) {
    if (_bkTree == null) return [];
    final queryRoot = wordRoot(word);
    if (queryRoot.isEmpty) return [];

    final results = _bkTree!.search(queryRoot, maxDistance);

    final resultWords = <WordItem>[];
    for (final String root in results) {
      final Set<WordItem>? words = _rootToWordsMap[root];
      if (words != null) resultWords.addAll(words);
    }
    return resultWords;
  }

  /// 返回词根恰好等于 [root] 的所有单词（未命中返回空列表）。
  List<WordItem> wordsForRoot(String root) {
    final Set<WordItem>? words = _rootToWordsMap[root];
    if (words == null || words.isEmpty) return const <WordItem>[];
    return List<WordItem>.unmodifiable(words);
  }
}

/// 词汇检索索引（用于「查找单词」）。
///
/// 原实现每次输入都对全表（万级）重新做正则归一化、子串判断与编辑距离，
/// 实时搜索下每次按键约 80-100ms，低端设备会明显卡顿。此索引：
/// 1. 归一化结果只预计算一次；
/// 2. 子串匹配走字符倒排索引（候选集为超集，再精确校验）；
/// 3. 模糊匹配走整词 BK-Tree；
/// 4. 词根近似沿用 [VocabularyOptimizer] 以保留原有易混词召回；
/// 5. 中文释义另建 1-gram / 2-gram 与长度倒排，先用必要条件收窄候选，
///    避免全表 `contains`；
/// 6. 排序一律先算分数（Schwartzian transform）再比较，避免比较器内重复
///    计算编辑距离。
/// 最终只对少量候选做编辑距离校验与排序。
class VocabularyLookupIndex {
  final List<WordItem> _words;
  final VocabularyOptimizer _optimizer;
  final List<String> _arNorm;
  final List<String> _zh;

  /// 中文释义分段倒排：token -> 词 id（按 [，；,;、] 切分）
  final Map<String, List<int>> _zhTokenExact;

  /// 中文释义单字倒排：字 -> 词 id（升序），用于「共字」必要条件过滤
  final Map<String, List<int>> _zhUnigram;

  /// 中文释义相邻二字倒排：二字 -> 词 id（升序）。
  ///
  /// 若某条释义**包含**查询串，则它必然包含查询串的全部相邻二字，因此该
  /// 倒排的交集是「子串命中」的精确超集，可替代原来的全表 `contains` 扫描。
  final Map<String, List<int>> _zhBigram;

  /// 中文释义长度倒排：UTF-16 长度 -> 词 id（升序）。
  ///
  /// 编辑距离 `< 4` 必然蕴含长度差 `<= 3`，故可用长度窗口替代全表扫描，
  /// 该过滤是必要条件，不改变召回集合。
  final Map<int, List<int>> _zhByLength;

  final Map<String, List<int>> _arExact;
  final Map<String, List<int>> _arChars;
  final _SimpleBKTree? _arTree;

  VocabularyLookupIndex._({
    required this._words,
    required this._optimizer,
    required this._arNorm,
    required this._zh,
    required this._zhTokenExact,
    required this._zhUnigram,
    required this._zhBigram,
    required this._zhByLength,
    required this._arExact,
    required this._arChars,
    required this._arTree,
  });

  factory VocabularyLookupIndex.build(List<WordItem> words, VocabularyOptimizer optimizer) {
    final List<String> arNorm = List<String>.generate(
      words.length, (int i) => words[i].arabic.removeAracicExtensionPart().trim());
    final List<String> zh = List<String>.generate(words.length, (int i) => words[i].chinese);

    final Map<String, List<int>> arExact = {};
    final Map<String, List<int>> arChars = {};
    final Map<String, List<int>> zhTokenExact = {};
    final Map<String, List<int>> zhUnigram = {};
    final Map<String, List<int>> zhBigram = {};
    final Map<int, List<int>> zhByLength = {};

    for(int i = 0; i < words.length; i++) {
      final String a = arNorm[i];
      if(a.isNotEmpty) {
        (arExact[a] ??= <int>[]).add(i);
        for(final String ch in a.split('').toSet()) {
          (arChars[ch] ??= <int>[]).add(i);
        }
      }
      // 中文释义按分隔符切分建倒排，供分段精确命中排序使用
      for(final String rawToken in zh[i].split(_zhTokenSplitter)) {
        final String token = rawToken.trim();
        if(token.isEmpty) continue;
        (zhTokenExact[token] ??= <int>[]).add(i);
      }
      // 中文释义的 1-gram / 2-gram 与长度倒排（posting 随 i 递增天然升序）
      final String zhText = zh[i];
      (zhByLength[zhText.length] ??= <int>[]).add(i);
      if(zhText.isEmpty) continue;
      // 按 UTF-16 码元切分，与 String.contains 的匹配口径完全一致。
      // 同一词条内重复出现的字 / 二字只登记一次，保持 posting 升序且无重复。
      final List<String> units = zhText.split('');
      final Set<String> seenUnigram = <String>{};
      final Set<String> seenBigram = <String>{};
      for(int k = 0; k < units.length; k++) {
        if(seenUnigram.add(units[k])) {
          (zhUnigram[units[k]] ??= <int>[]).add(i);
        }
        if(k + 1 < units.length) {
          final String bigram = units[k] + units[k + 1];
          if(seenBigram.add(bigram)) {
            (zhBigram[bigram] ??= <int>[]).add(i);
          }
        }
      }
    }

    return VocabularyLookupIndex._(
      words: words,
      optimizer: optimizer,
      arNorm: arNorm,
      zh: zh,
      zhTokenExact: zhTokenExact,
      zhUnigram: zhUnigram,
      zhBigram: zhBigram,
      zhByLength: zhByLength,
      arExact: arExact,
      arChars: arChars,
      arTree: arExact.isEmpty
          ? null
          : _SimpleBKTree(
              arExact.keys.where((String s) => s.length <= _maxFuzzyKeyLength),
              getLevenshtein,
            ),
    );
  }

  /// 中文释义分段分隔符（预编译，避免每条词条都新建 RegExp）
  static final RegExp _zhTokenSplitter = RegExp(r'[，；,;、]');

  /// 参与模糊检索的最长归一化词长：更长的多为短语，改用子串匹配，
  /// 避免长字符串的编辑距离拖慢 BK-Tree 构建。
  static const int _maxFuzzyKeyLength = 12;

  /// 原扫描使用的编辑距离阈值（严格小于该值才算命中）
  static int _editLimit(String q) => 6 ~/ (q.length * 0.5 + 1);

  /// 主入口：按输入自动判断阿语/中文
  List<WordItem> lookup(String rawQuery) {
    final String query = rawQuery.trim();
    if(query.isEmpty) return <WordItem>[];
    return query.isArabic() ? _lookupArabic(query) : _lookupChinese(query);
  }

  List<WordItem> _lookupArabic(String query) {
    final String q = query.removeAracicExtensionPart().trim();
    if(q.isEmpty) return <WordItem>[];

    final List<int> result = <int>[];
    final Set<int> added = <int>{};

    // 1) 词根近似：与原实现一致，保留原有召回（不做二次校验）
    final int rootTolerance = 4 ~/ (q.length * 0.5 + 1);
    for(final WordItem w in _optimizer.findSimilarWords(
        WordItem(arabic: query, chinese: query, explanation: "", id: -1, className: ""),
        maxDistance: rootTolerance)) {
      if(w.id >= 0 && w.id < _words.length && added.add(w.id)) result.add(w.id);
    }

    // 2) 整词模糊 + 3) 子串（字符倒排返回超集）
    final Set<int> candidates = <int>{};
    candidates.addAll(_fuzzyCandidates(q, _arTree, _arExact, max(0, _editLimit(q) - 1)));
    candidates.addAll(_charCandidates(q, _arChars));

    final int limit = _editLimit(q);
    for(final int i in candidates) {
      if(added.contains(i)) continue;
      final String a = _arNorm[i];
      final bool hit = a.contains(q) ||
          (q.length >= 3 && (q.length - a.length).abs() <= limit && getLevenshtein(q, a) < limit);
      if(hit) {
        added.add(i);
        result.add(i);
      }
    }

    // 精确词根加权：命中已知词根时，其家族优先展示
    final Set<int> exactRootIds = <int>{};
    final String qKey = normalizeRootKey(query);
    if (qKey.isNotEmpty) {
      for (final WordItem w in _optimizer.wordsForRoot(qKey)) {
        if (w.id >= 0 && w.id < _words.length) {
          exactRootIds.add(w.id);
          if (added.add(w.id)) result.add(w.id);
        }
      }
    }

    // Schwartzian transform：编辑距离对每个候选只算一次，再按「精确词根优先，
    // 其次编辑距离」排序。比较器的判定结果与逐个现算完全一致。
    final Map<int, int> distance = <int, int>{
      for (final int id in result) id: getLevenshtein(q, _arNorm[id]),
    };
    result.sort((int a, int b) {
      final bool ea = exactRootIds.contains(a);
      final bool eb = exactRootIds.contains(b);
      if (ea != eb) return ea ? -1 : 1;
      return distance[a]!.compareTo(distance[b]!);
    });
    return [for(final int i in result) _words[i]];
  }

  /// 中文检索：先由 1-gram / 2-gram 倒排与长度倒排取候选，再对候选打分排序。
  ///
  /// 原实现每按一次键都要对全表做 `contains` 并对**每个**词条算一次编辑距离，
  /// 3000+ 词时单次 20~60ms。改造后先取「必要条件的超集」作候选，再用与原
  /// 实现完全相同的判定收敛，故命中集合与排序语义均不变：
  /// - 子串命中 ⇒ 包含查询串的全部相邻二字（单字查询退化为单字倒排）；
  /// - 模糊命中要求 `|长度差| <= 3` 且与查询至少共用一个字。
  List<WordItem> _lookupChinese(String query) {
    final int qLen = query.length;
    final List<String> qChars = query.split('');

    final Set<int> candidates = <int>{};
    candidates.addAll(_zhSubstringCandidates(qChars));
    if(qLen >= 3) {
      candidates.addAll(_zhFuzzyCandidates(qChars, qLen));
    }

    // 按 id 升序校验，保证与改造前「全表顺序扫描」的输入序列一致
    final List<int> candidateIds = candidates.toList(growable: false);
    candidateIds.sort();
    final List<int> result = <int>[];
    for(final int i in candidateIds) {
      final String c = _zh[i];
      if(c.contains(query)) {
        result.add(i);
        continue;
      }
      if(qLen >= 3 && getLevenshtein(query, c) < 4) {
        if(qChars.any((String ch) => c.contains(ch))) result.add(i);
      }
    }

    // 分段精确命中（排序键之一）
    final Set<int> exactTokenIds = <int>{};
    final List<int>? tokenHits = _zhTokenExact[query];
    if(tokenHits != null) exactTokenIds.addAll(tokenHits);

    // Schwartzian transform：每个候选的 4 个排序键只算一次
    final Map<int, _ZhScore> scores = <int, _ZhScore>{
      for (final int i in result) i: _ZhScore.of(query, _zh[i], exactTokenIds.contains(i)),
    };
    result.sort((int a, int b) => scores[a]!.compareTo(scores[b]!));
    return [for(final int i in result) _words[i]];
  }

  /// 子串命中的候选（超集）：包含查询串全部相邻二字的词条。
  /// 单字查询直接取单字倒排（此时是精确集合）。
  List<int> _zhSubstringCandidates(List<String> qChars) {
    if(qChars.isEmpty) return const <int>[];
    if(qChars.length == 1) {
      return _zhUnigram[qChars.first] ?? const <int>[];
    }
    final List<List<int>> postings = <List<int>>[];
    for(int k = 0; k + 1 < qChars.length; k++) {
      final List<int>? posting = _zhBigram[qChars[k] + qChars[k + 1]];
      if(posting == null || posting.isEmpty) return const <int>[];
      postings.add(posting);
    }
    return _intersectSorted(postings);
  }

  /// 模糊命中的候选（必要条件超集）：长度差 <= 3，且与查询至少共用一个字。
  List<int> _zhFuzzyCandidates(List<String> qChars, int qLen) {
    final Set<int> shared = <int>{};
    for(final String ch in qChars.toSet()) {
      final List<int>? posting = _zhUnigram[ch];
      if(posting != null) shared.addAll(posting);
    }
    if(shared.isEmpty) return const <int>[];
    final List<int> out = <int>[];
    for(int len = qLen - 3; len <= qLen + 3; len++) {
      if(len < 0) continue;
      final List<int>? posting = _zhByLength[len];
      if(posting == null) continue;
      for(final int id in posting) {
        if(shared.contains(id)) out.add(id);
      }
    }
    return out;
  }

  Set<int> _fuzzyCandidates(String q, _SimpleBKTree? tree, Map<String, List<int>> exact, int tolerance) {
    final Set<int> out = <int>{};
    if(tree == null || q.isEmpty || tolerance <= 0) return out;
    for(final String key in tree.search(q, tolerance)) {
      final List<int>? idxs = exact[key];
      if(idxs != null) out.addAll(idxs);
    }
    return out;
  }

  /// 字符倒排交集：返回「包含 [text] 全部字符」的候选（子串匹配的超集）
  List<int> _charCandidates(String text, Map<String, List<int>> index) {
    if(text.isEmpty) return const <int>[];
    final List<String> chars = text.split('').toSet().toList();
    List<int>? smallest;
    String? smallestChar;
    for(final String ch in chars) {
      final List<int>? posting = index[ch];
      if(posting == null || posting.isEmpty) return const <int>[];
      if(smallest == null || posting.length < smallest.length) {
        smallest = posting;
        smallestChar = ch;
      }
    }
    if(smallest == null || smallest.isEmpty) return const <int>[];
    final List<List<int>> others = [
      for(final String ch in chars) if(ch != smallestChar) index[ch]!,
    ];
    if(others.isEmpty) return smallest;
    final List<int> out = <int>[];
    for(final int candidate in smallest) {
      bool ok = true;
      for(final List<int> list in others) {
        if(!_sortedContains(list, candidate)) {
          ok = false;
          break;
        }
      }
      if(ok) out.add(candidate);
    }
    return out;
  }

  /// 在升序列表中二分查找（倒排表按索引升序构建）
  static bool _sortedContains(List<int> sorted, int value) {
    int lo = 0;
    int hi = sorted.length - 1;
    while(lo <= hi) {
      final int mid = (lo + hi) >> 1;
      final int v = sorted[mid];
      if(v == value) return true;
      if(v < value) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return false;
  }

  /// 多个升序倒排表求交集（从最短表出发，其余表二分查找）
  static List<int> _intersectSorted(List<List<int>> postings) {
    if(postings.isEmpty) return const <int>[];
    if(postings.length == 1) return postings.first;
    List<int> smallest = postings.first;
    for(final List<int> posting in postings) {
      if(posting.length < smallest.length) smallest = posting;
    }
    final List<List<int>> others = <List<int>>[
      for(final List<int> posting in postings)
        if(!identical(posting, smallest)) posting,
    ];
    final List<int> out = <int>[];
    for(final int candidate in smallest) {
      bool ok = true;
      for(final List<int> other in others) {
        if(!_sortedContains(other, candidate)) {
          ok = false;
          break;
        }
      }
      if(ok) out.add(candidate);
    }
    return out;
  }
}

/// 中文检索的预计算排序键（Schwartzian transform）。
///
/// 排序优先级与原实现逐条一致：① 整串完全相等 → ② 释义分段精确命中 →
/// ③ 整串包含 → ④ 整串编辑距离。所有键在排序前算好，比较器内只做字段比较。
class _ZhScore implements Comparable<_ZhScore> {
  final bool exact;
  final bool token;
  final bool contains;
  final int distance;

  const _ZhScore(this.exact, this.token, this.contains, this.distance);

  factory _ZhScore.of(String query, String text, bool tokenHit) {
    final bool contains = text.contains(query);
    return _ZhScore(
      text == query,
      tokenHit,
      contains,
      // 与改造前一致：无论是否子串命中都要算编辑距离作为最终排序键
      getLevenshtein(query, text),
    );
  }

  @override
  int compareTo(_ZhScore other) {
    if(exact != other.exact) return exact ? -1 : 1;
    if(token != other.token) return token ? -1 : 1;
    if(contains != other.contains) return contains ? -1 : 1;
    return distance.compareTo(other.distance);
  }
}

/// 1. 初始化: BKSearch.init(['ktb', 'maktaba', ...]);
/// 2. 搜索: var results = BKSearch.search('kitab');
@immutable
class BKSearch {
  // 私有构造函数，防止外部实例化
  const BKSearch._();
  
  // 单例实例
  static final VocabularyOptimizer _optimizer = VocabularyOptimizer();
  static VocabularyLookupIndex? _lookupIndex;
  static bool _isInitialized = false;

  static final Logger logger = Logger("BKT");

  /// [必须调用] 初始化搜索引擎
  /// 通常在 App 启动或加载词库时调用
  static void init(List<WordItem> allWords) {
    if (_isInitialized) return; // 避免重复初始化
    rebuild(allWords);
  }

  /// [强制重建] 无论是否已初始化都重建索引。
  /// 导入新词库或恢复备份数据后调用，保证新词立即可搜。
  static void rebuild(List<WordItem> allWords) {
    logger.info("正在构建搜索索引，词库大小: ${allWords.length}...");
    _optimizer.build(allWords);
    _lookupIndex = VocabularyLookupIndex.build(allWords, _optimizer);
    RootIndex.instance.rebuild(allWords);
    _isInitialized = true;
    logger.info("搜索索引构建完成");
  }

  /// 词汇检索（「查找单词」）：阿语/中文的子串与模糊匹配，结果按编辑距离排序。
  static List<WordItem> lookup(String query) {
    if (!_isInitialized || _lookupIndex == null) {
      logger.warning("警告: BKSearch 尚未初始化，无法执行词汇检索");
      return <WordItem>[];
    }
    return _lookupIndex!.lookup(query);
  }

  /// 普通搜索: 返回所有相似词列表
  /// [query] : 用户输入的单词
  /// [threshold] : 容错阈值，默认 1 (允许 1 个字符的编辑距离差异)
  static List<WordItem> search(WordItem query, {int threshold = 1}) {
    if (!_isInitialized) {
      logger.warning("警告: BKSearch 尚未初始化，请先调用 init()");
      return [];
    }
    return _optimizer.findSimilarWords(query, maxDistance: threshold);
  }

  /// [核心功能] 分级搜索混淆词
  /// 返回一个 Map，key 为优先级 (1-4)，value 为符合该优先级的单词列表。
  /// 
  /// Tier 1: 同根 + 同词性 (最高质量)
  /// Tier 2: 近根(dist=1) + 同词性
  /// Tier 3: 同根 + 异词性
  /// Tier 4: 近根(dist=1) + 异/未知词性
  static Map<int, List<WordItem>> searchWithTiers(WordItem targetWord) {
    if (!_isInitialized) {
      logger.warning("警告: BKSearch 尚未初始化，无法执行分级搜索");
      return {1: [], 2: [], 3: [], 4: []};
    }

    // 1. 分析目标词（优先使用词库提供的词根/词性，缺省时由 wordRoot 回退到词干提取）
    final targetAnalysis = AnalysisResult(wordRoot(targetWord), "Provided", wordPos(targetWord));
    
    // 2. 使用 BK-Tree 快速获取候选词 (词根距离 <= 1)
    // 这一步利用了索引，极大减少了计算量
    final candidates = _optimizer.findSimilarWords(targetWord, maxDistance: 1);

    final Map<int, List<WordItem>> result = {
      1: [],
      2: [],
      3: [],
      4: [],
    };

    // 3. 遍历候选词，进行精细分类
    for (WordItem candidateStr in candidates) {
      if (candidateStr == targetWord) continue; // 跳过自己

      final candidateAnalysis = AnalysisResult(wordRoot(candidateStr), "Provided", wordPos(candidateStr));
      
      int tier = _calculateTier(targetAnalysis, candidateAnalysis);
      if (tier > 0) {
        result[tier]!.add(candidateStr);
      }
    }

    return result;
  }

  /// 检查是否已经准备好
  static bool get isReady => _isInitialized;
}

/// 词根索引：把带词根数据的词按归一化词根聚合，供词根模式（复习 / 总览 /
/// 收藏）使用。
///
/// 只收录 [WordItem.root] 非空的词——无词根词的「词根」是从词形猜的，
/// 拿它聚合会把不相关的词绑到同一张根卡上。
class RootIndex {
  RootIndex._();

  static final RootIndex instance = RootIndex._();

  final Map<String, RootEntry> _byKey = <String, RootEntry>{};
  final Map<int, RootEntry> _byWordId = <int, RootEntry>{};
  final Map<int, RootEntry> _byCardId = <int, RootEntry>{};
  List<RootEntry> _entries = const <RootEntry>[];

  /// 全部词根，按同根词数量降序（词多的词根更值得先学）。
  List<RootEntry> get entries => _entries;

  bool get hasRoots => _entries.isNotEmpty;

  /// 重建索引。词库任何变动都要经过这里（[BKSearch.rebuild] 已代调）。
  ///
  /// 关闭「允许算法推导的词根」时只收有明确标注的词：没有标注的词既不建根卡，
  /// 也不进词根题，避免把推导错的词根当成学习单位。
  void rebuild(List<WordItem> words) {
    _byKey.clear();
    _byWordId.clear();
    _byCardId.clear();
    final Map<String, List<WordItem>> grouped = <String, List<WordItem>>{};
    for (final WordItem word in words) {
      // 关闭推导时只认明确标注：无标注或标注不足三母的词都不建根卡。
      if (!rootDeriveFallback && rootAnnotation(word).isEmpty) continue;
      final String key = wordRoot(word);
      // 一个字母的「词根」只可能来自虚词或脏数据，不构成词根卡。
      if (key.length < 2) continue;
      grouped.putIfAbsent(key, () => <WordItem>[]).add(word);
    }
    final List<RootEntry> entries = <RootEntry>[];
    grouped.forEach((String key, List<WordItem> group) {
      final RootEntry? entry = buildRootEntry(key, group);
      if (entry == null) return;
      entries.add(entry);
      for (final int wordId in entry.wordIds) {
        _byWordId[wordId] = entry;
      }
      // 52 位哈希碰撞概率可忽略；真撞了以先出现者为准，不能让一张根卡对应两套词。
      _byCardId.putIfAbsent(entry.cardId, () => entry);
      _byKey[key] = entry;
    });
    entries.sort((RootEntry a, RootEntry b) {
      final int byCount = b.words.length.compareTo(a.words.length);
      if (byCount != 0) return byCount;
      return a.display.compareTo(b.display);
    });
    _entries = List<RootEntry>.unmodifiable(entries);
  }

  RootEntry? ofWord(int wordId) => _byWordId[wordId];

  RootEntry? ofCardId(int cardId) => _byCardId[cardId];

  RootEntry? byKey(String key) => _byKey[key];

  void clear() {
    _byKey.clear();
    _byWordId.clear();
    _byCardId.clear();
    _entries = const <RootEntry>[];
  }
}
