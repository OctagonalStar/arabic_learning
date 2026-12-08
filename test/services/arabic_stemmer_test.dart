// 词根解析：叠音符（shadda）、词式补全与脏词根过滤。
//
// 纯函数，不需要 Flutter binding；`RootIndex` 部分只依赖 `wordRoot`。

import 'package:arabic_learning/models/dict.dart' show WordItem;
import 'package:arabic_learning/services/search.dart' show ArabicStemmer, RootIndex;
import 'package:flutter_test/flutter_test.dart';

void main() {
  final ArabicStemmer stemmer = ArabicStemmer();

  group('叠音符：词尾 shadda 表示 R3 重叠，要补回一个字母', () {
    test('过去式三母重母动词', () {
      expect(stemmer.extractRoot('مَدَّ'), 'مدد');
      expect(stemmer.extractRoot('شَدَّ'), 'شدد');
    });

    test('现在式 / 带前缀的词形', () {
      expect(stemmer.extractRoot('يَمُدُّ'), 'مدد');
    });

    test('带宾格尾 ـًا 的词', () {
      expect(stemmer.extractRoot('جِدًّا'), 'جدد');
    });

    test('词中 shadda 属于 Form II 重叠词式，不能复制', () {
      expect(stemmer.extractRoot('عَلَّمَ'), 'علم');
      expect(stemmer.extractRoot('دَرَّسَ'), 'درس');
      expect(stemmer.extractRoot('مُعَلِّم'), 'علم');
    });
  });

  group('词式补全：四字母名词与前后缀', () {
    test('مصدر تفعيل', () {
      expect(stemmer.extractRoot('تَدْرِيس'), 'درس');
    });

    test('فعّال 词式', () {
      expect(stemmer.extractRoot('كِتَابٌ'), 'كتب');
      expect(stemmer.extractRoot('سَلَام'), 'سلم');
    });

    test('前缀 + 定冠词', () {
      expect(stemmer.extractRoot('وَالْكِتَابُ'), 'كتب');
    });

    test('مفعل 名词', () {
      expect(stemmer.extractRoot('مَدْرَسَةٌ'), 'درس');
    });
  });

  test('虚词算不出三母词根时返回空串，不再回吐一两个字母', () {
    expect(stemmer.extractRoot('فِي'), '');
    expect(stemmer.extractRoot('مِن'), '');
    expect(stemmer.extractRoot('و'), '');
  });

  group('RootIndex 只接受真正的三母/四母词根', () {
    const List<WordItem> words = <WordItem>[
      // 单个字母的「词根」只可能来自虚词或脏数据。
      WordItem(arabic: 'وَ', chinese: '和', explanation: '', className: '第一课', id: 0, root: 'و'),
      WordItem(arabic: 'كَتَبَ', chinese: '写', explanation: '', className: '第一课', id: 1, root: 'ك ت ب'),
      WordItem(arabic: 'كِتَاب', chinese: '书', explanation: '', className: '第一课', id: 2, root: 'ك ت ب'),
      // 无词根字段的词不参与词根卡。
      WordItem(arabic: 'قَلَم', chinese: '笔', explanation: '', className: '第一课', id: 3),
    ];

    setUp(() => RootIndex.instance.rebuild(words));
    tearDown(() => RootIndex.instance.clear());

    test('单字母词根被过滤，词根卡只统计有效词根', () {
      expect(RootIndex.instance.hasRoots, isTrue);
      expect(RootIndex.instance.ofWord(0), isNull);
      expect(RootIndex.instance.ofWord(3), isNull);
      expect(RootIndex.instance.entries.length, 1);
      expect(RootIndex.instance.ofWord(1)?.wordIds, <int>[1, 2]);
    });
  });
}