// 词根索引：按归一化词根聚合同根词，并给根卡 id 反查。
import 'package:arabic_learning/models/dict.dart' show WordItem;
import 'package:arabic_learning/models/root.dart' show RootEntry, rootCardId;
import 'package:arabic_learning/services/search.dart'
    show RootIndex, rootDeriveFallback, wordRoot;
import 'package:flutter_test/flutter_test.dart';

const List<WordItem> _words = <WordItem>[
  WordItem(arabic: 'كتب', chinese: '写', explanation: '', className: '', id: 0, root: 'ك ت ب'),
  WordItem(arabic: 'كتاب', chinese: '书', explanation: '', className: '', id: 1, root: 'ك ت ب'),
  WordItem(arabic: 'قلم', chinese: '笔', explanation: '', className: '', id: 2, root: 'ق ل م'),
  WordItem(arabic: 'هذا', chinese: '这', explanation: '', className: '', id: 3),
];

void main() {
  setUp(() => RootIndex.instance.rebuild(_words));
  tearDown(() => RootIndex.instance.clear());

  test('只聚合带词根数据的单词', () {
    expect(RootIndex.instance.hasRoots, isTrue);
    expect(RootIndex.instance.entries.length, 2);
    expect(RootIndex.instance.ofWord(3), isNull);
  });

  test('同根词按下标聚合，释义取最简形式', () {
    final RootEntry root = RootIndex.instance.ofWord(0)!;
    expect(root.words.map((WordItem word) => word.id), <int>[0, 1]);
    expect(root.meaning, '写');
    expect(root.key, wordRoot(_words[0]));
  });

  test('根卡 id 可反查，且与词根内容绑定', () {
    final RootEntry root = RootIndex.instance.ofWord(1)!;
    expect(root.cardId, rootCardId(root.key));
    expect(RootIndex.instance.ofCardId(root.cardId)?.key, root.key);
    expect(RootIndex.instance.byKey(root.key)?.key, root.key);
  });

  test('关闭算法推导时只收有明确标注的词根', () {
    const List<WordItem> words = <WordItem>[
      // 有标注：进索引。
      WordItem(arabic: 'كَتَبَ', chinese: '写', explanation: '', className: '', id: 0, root: 'ك ت ب'),
      // 只有两个字母的标注不算标注，关闭推导时不建根卡。
      WordItem(arabic: 'عَلِمَ', chinese: '知道', explanation: '', className: '', id: 1, root: 'ع ل'),
      // 无标注的词只能靠推导。
      WordItem(arabic: 'مَدْرَسَة', chinese: '学校', explanation: '', className: '', id: 2),
    ];
    expect(rootDeriveFallback, isFalse);
    RootIndex.instance.rebuild(words);
    expect(RootIndex.instance.entries.length, 1);
    expect(RootIndex.instance.ofWord(1), isNull);
    expect(RootIndex.instance.ofWord(2), isNull);

    rootDeriveFallback = true;
    addTearDown(() => rootDeriveFallback = false);
    RootIndex.instance.rebuild(words);
    expect(RootIndex.instance.entries.length, 3);
    expect(RootIndex.instance.ofWord(1)?.key, 'علم');
    expect(RootIndex.instance.ofWord(2)?.key, 'درس');
  });

  test('clear 后索引为空', () {
    RootIndex.instance.clear();
    expect(RootIndex.instance.hasRoots, isFalse);
    expect(RootIndex.instance.entries, isEmpty);
    expect(RootIndex.instance.ofWord(0), isNull);
  });
}