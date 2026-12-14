// 词根解析：叠音符（shadda）、词式补全与脏词根过滤。
//
// 纯函数，不需要 Flutter binding；`RootIndex` 部分只依赖 `wordRoot`。

import 'package:arabic_learning/models/dict.dart' show WordItem;
import 'package:arabic_learning/services/search.dart'
    show ArabicStemmer, RootIndex, rootAnnotation, wordRoot;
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

  group('词式库落空时的剥离残留', () {
    test('五母以上的残留当无词根，四母仍采信', () {
      // إِبْرِيل / نَيْسَان 这类外来词剥完还剩六母，当词根只会把无关词归到一起。
      expect(stemmer.extractRoot('إِبْرِيلُ'), '');
      expect(stemmer.extractRoot('إِبْرَاهِيمُ'), '');
      // 四母真词根（برزخ / بعثر）必须保留。
      expect(stemmer.extractRoot('بَرْزَخ'), 'برزخ');
      expect(stemmer.extractRoot('بَعْثَرَ'), 'بعثر');
    });
  });

  group('派生词式与逐层剥离', () {
    test('مفعول / 派生名词剥到三母', () {
      expect(stemmer.extractRoot('مَعْلُومَاتٌ'), 'علم');
      expect(stemmer.extractRoot('عُلُوم'), 'علم');
      expect(stemmer.extractRoot('الْكَوْنُ'), 'كون');
    });

    test('فعيل / فعول / نسبة', () {
      expect(stemmer.extractRoot('بَخِيلٌ'), 'بخل');
      expect(stemmer.extractRoot('بَحْرِيٌّ'), 'بحر');
    });

    test('مفاعلة 先剥后缀再剥 م', () {
      expect(stemmer.extractRoot('مُقَاوَلَة'), 'قول');
      expect(stemmer.extractRoot('الْمُقَاوَلَةُ'), 'قول');
    });

    test('词尾 ة 后的 shadda 视为重叠', () {
      expect(stemmer.extractRoot('جَدَّةٌ'), 'جدد');
      expect(stemmer.extractRoot('مَرَّةٌ'), 'مرر');
    });
  });

  group('wordRoot：词库标注优先，标注缺失时才推导', () {
    test('空格分隔的词根不被当成复数标记截断', () {
      // 回归：曾用 `removeAracicExtensionPart` 归一化词根，它把独立的 ج / م 当
      // 复数标记，于是 `ع ل م` 变成 `ع ل`、`أ ج ر` 变成 `ا`。
      const WordItem knowledge = WordItem(
        arabic: 'عِلْم',
        chinese: '知识',
        explanation: '',
        className: '第一课',
        id: 0,
        root: 'ع ل م',
      );
      const WordItem wage = WordItem(
        arabic: 'أَجْر',
        chinese: '报酬',
        explanation: '',
        className: '第一课',
        id: 1,
        root: 'أ ج ر',
      );
      expect(wordRoot(knowledge), 'علم');
      expect(wordRoot(wage), 'اجر');
    });

    test('rootAnnotation 只认三母以上的标注', () {
      const WordItem annotated = WordItem(
        arabic: 'عَلِمَ',
        chinese: '知道',
        explanation: '',
        className: '第一课',
        id: 0,
        root: 'ع ل م',
      );
      expect(rootAnnotation(annotated), 'علم');
      const WordItem short = WordItem(
        arabic: 'عَلِمَ',
        chinese: '知道',
        explanation: '',
        className: '第一课',
        id: 1,
        root: 'ع ل',
      );
      expect(rootAnnotation(short), isEmpty);
    });

    test('两母标注不采信，改用词形推导', () {
      const WordItem particle = WordItem(
        arabic: 'إِذَا',
        chinese: '如果',
        explanation: '',
        className: '第一课',
        id: 2,
        root: 'إذ',
      );
      expect(wordRoot(particle), 'اذا');
    });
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