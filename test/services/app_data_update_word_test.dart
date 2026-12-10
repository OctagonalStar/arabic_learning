// 手动改词：AppData.updateWord 必须保持 id 与顺序不变，并同步派生索引。
import 'package:arabic_learning/models/dict.dart' show DictData, SourceItem, WordItem;
import 'package:arabic_learning/services/app_data.dart' show AppData;
import 'package:arabic_learning/services/search.dart' show BKSearch;
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_env.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const WordItem first = WordItem(arabic: 'كِتَابٌ', chinese: '书', explanation: '书籍', className: '第一课', id: 0);
  const WordItem second = WordItem(arabic: 'قَلَمٌ', chinese: '笔', explanation: '', className: '第一课', id: 1);

  setUpAll(() async {
    mockPathProvider();
    mockStorage(<String, Object>{});
    await AppData().init();
    if (AppData().isFirstStart) {
      await AppData().initStorageValue();
    }
  });

  setUp(() {
    AppData().wordData = const DictData(words: <WordItem>[first, second], classes: <SourceItem>[]);
    BKSearch.rebuild(AppData().wordData.words);
  });

  test('按 id 就地替换，id 与顺序不变', () {
    const WordItem edited = WordItem(
      arabic: 'قَلَمٌ',
      chinese: '钢笔',
      explanation: '写字工具',
      className: '第一课',
      id: 1,
    );
    expect(AppData().updateWord(edited), isTrue);

    final List<WordItem> words = AppData().wordData.words;
    expect(words.length, 2);
    expect(words[0].arabic, 'كِتَابٌ');
    expect(words[1].id, 1);
    expect(words[1].chinese, '钢笔');
    expect(words[1].explanation, '写字工具');
  });

  test('id 越界返回 false 且不改动数据', () {
    const WordItem outOfRange = WordItem(arabic: 'قَلَمٌ', chinese: '越界', explanation: '', className: '第一课', id: 9);
    expect(AppData().updateWord(outOfRange), isFalse);
    expect(AppData().wordData.words[1].chinese, '笔');
  });

  test('非名词写入的阴阳性被置空', () {
    const WordItem edited = WordItem(
      arabic: 'قَلَمٌ',
      chinese: '笔',
      explanation: '',
      className: '第一课',
      id: 1,
      pos: 'Verbs',
      gender: true,
    );
    expect(AppData().updateWord(edited), isTrue);
    expect(AppData().wordData.words[1].gender, isNull);
  });

  test('改完词形后检索索引按新词重建', () {
    const WordItem edited = WordItem(arabic: 'مَكْتَبٌ', chinese: '书', explanation: '书籍', className: '第一课', id: 0);
    expect(AppData().updateWord(edited), isTrue);
    expect(BKSearch.lookup('مكتب').map((WordItem w) => w.id), contains(0));
  });
}
