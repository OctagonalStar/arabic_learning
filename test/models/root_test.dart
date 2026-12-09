// 词根模型纯函数：根卡身份稳定性与词根释义推导。
import 'package:arabic_learning/models/dict.dart' show WordItem;
import 'package:arabic_learning/models/root.dart';
import 'package:flutter_test/flutter_test.dart';

WordItem _word({
  required String arabic,
  required String chinese,
  required int id,
  String root = '',
}) {
  return WordItem(
    arabic: arabic,
    chinese: chinese,
    explanation: '',
    className: '',
    id: id,
    root: root,
  );
}

void main() {
  group('rootCardId', () {
    test('空词根返回 -1', () {
      expect(rootCardId(''), -1);
    });

    test('同一词根恒定、落在负数区间、不同词根不冲突', () {
      final int id = rootCardId('كتب');
      expect(id, isNegative);
      expect(rootCardId('كتب'), id);
      expect(rootCardId('قلم'), isNot(id));
      expect(rootCardId('درس'), isNot(id));
    });
  });

  group('simplestFirst', () {
    test('字母最少优先，其次释义更短，再按 id', () {
      final List<WordItem> ordered = simplestFirst(<WordItem>[
        _word(arabic: 'مكتبة', chinese: '图书馆', id: 2),
        _word(arabic: 'كتاب', chinese: '书', id: 1),
        _word(arabic: 'كتب', chinese: '写', id: 0),
        _word(arabic: 'كتب', chinese: '写，书写', id: 3),
      ]);
      expect(ordered.map((WordItem word) => word.id), <int>[0, 3, 1, 2]);
    });

    test('忽略发音符号与扩展部分', () {
      final List<WordItem> ordered = simplestFirst(<WordItem>[
        _word(arabic: 'كِتَابٌ', chinese: '书', id: 1),
        _word(arabic: 'كُتُبٌ (ج)', chinese: '书籍', id: 0),
      ]);
      expect(ordered.first.id, 0);
    });
  });

  group('deriveRootMeaning', () {
    test('单词直接用自身释义', () {
      expect(deriveRootMeaning(<WordItem>[_word(arabic: 'قلم', chinese: '笔', id: 0)]), '笔');
    });

    test('最简词形为底，拼接出现 ≥2 次的公共义项', () {
      final String meaning = deriveRootMeaning(<WordItem>[
        _word(arabic: 'كتب', chinese: '写', id: 0),
        _word(arabic: 'كتاب', chinese: '学生，书', id: 1),
        _word(arabic: 'مكتبة', chinese: '学生证，学生', id: 2),
      ]);
      expect(meaning, '写、学生');
    });

    test('无公共义项时只用最简词形释义', () {
      final String meaning = deriveRootMeaning(<WordItem>[
        _word(arabic: 'كتب', chinese: '写', id: 0),
        _word(arabic: 'كتاب', chinese: '书', id: 1),
      ]);
      expect(meaning, '写');
    });
  });

  group('buildRootEntry', () {
    test('空键或空词表返回 null', () {
      expect(buildRootEntry('', <WordItem>[_word(arabic: 'كتب', chinese: '写', id: 0)]), isNull);
      expect(buildRootEntry('كتب', <WordItem>[]), isNull);
    });

    test('按最简形式排序，展示取出现最多的词根写法', () {
      final RootEntry? entry = buildRootEntry('كتب', <WordItem>[
        _word(arabic: 'كتاب', chinese: '书', id: 1, root: 'ك ت ب'),
        _word(arabic: 'كتب', chinese: '写', id: 0, root: 'ك ت ب'),
        _word(arabic: 'مكتبة', chinese: '图书馆', id: 2, root: 'ك ت ب '),
      ]);
      expect(entry, isNotNull);
      expect(entry!.simplest.id, 0);
      expect(entry.display, 'ك ت ب');
      expect(entry.cardId, rootCardId('كتب'));
      expect(entry.wordIds, <int>[0, 1, 2]);
    });

    test('词根展示不会被「独立 م」规则截断末母', () {
      final RootEntry? entry = buildRootEntry('علم', <WordItem>[
        _word(arabic: 'علم', chinese: '知识', id: 0, root: 'ع ل م'),
        _word(arabic: 'معلم', chinese: '老师', id: 1, root: 'ع ل م'),
      ]);
      expect(entry!.display, 'ع ل م');
      expect(entry.display.replaceAll(' ', ''), entry.key);
    });

    test('无间隔展示开关只改 display，不改词根身份', () {
      final List<WordItem> words = <WordItem>[
        _word(arabic: 'كتب', chinese: '写', id: 0, root: 'ك ت ب'),
      ];
      final RootEntry spaced = buildRootEntry('كتب', words)!;
      compactRootDisplay = true;
      addTearDown(() => compactRootDisplay = false);
      final RootEntry compact = buildRootEntry('كتب', words)!;
      expect(compact.display, 'كتب');
      expect(compact.key, spaced.key);
      expect(compact.cardId, spaced.cardId);
    });
  });
}