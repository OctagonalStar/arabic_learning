// 词根模式：三档切换、完全模式迁移、根卡重定向与不可回退约束。
import 'package:arabic_learning/models/dict.dart' show DictData, SourceItem, WordItem;
import 'package:arabic_learning/models/root.dart' show RootEntry;
import 'package:arabic_learning/services/app_data.dart' show AppData;
import 'package:arabic_learning/services/fsrs.dart' show FSRS, FSRSConfig;
import 'package:arabic_learning/services/search.dart' show RootIndex;
import 'package:fsrs/fsrs.dart' show Card, Rating, ReviewLog, Scheduler;
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_env.dart';

const List<WordItem> _words = <WordItem>[
  WordItem(arabic: 'كتب', chinese: '写', explanation: '', className: '', id: 0, root: 'ك ت ب'),
  WordItem(arabic: 'كتاب', chinese: '书', explanation: '', className: '', id: 1, root: 'ك ت ب'),
  WordItem(arabic: 'قلم', chinese: '笔', explanation: '', className: '', id: 2),
];

FSRSConfig _config(List<Card> cards, {int rootMode = 0}) {
  return FSRSConfig(
    enabled: true,
    scheduler: Scheduler(),
    rootMode: rootMode,
    cards: cards,
    reviewLogs: <ReviewLog>[
      for (final Card card in cards)
        ReviewLog(cardId: card.cardId, rating: Rating.good, reviewDateTime: DateTime.now()),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    mockPathProvider();
    mockStorage(<String, Object>{});
    await AppData().init();
    if (AppData().isFirstStart) {
      await AppData().initStorageValue();
    }
    FSRS().init();
  });

  setUp(() {
    AppData().wordData = const DictData(words: _words, classes: <SourceItem>[]);
    RootIndex.instance.rebuild(_words);
    FSRS().config = _config(<Card>[]);
  });

  test('词库没有词根数据时不能进入完全模式', () {
    RootIndex.instance.clear();
    expect(FSRS().setRootMode(2), isFalse);
    expect(FSRS().config.rootMode, 0);
  });

  test('进入完全模式：同根卡合并为根卡，取最早到期的一张，无词根词保留', () {
    final DateTime now = DateTime.now();
    final DateTime earliest = now.subtract(const Duration(days: 2));
    FSRS().config = _config(<Card>[
      Card(cardId: 0, due: now.add(const Duration(days: 5))),
      Card(cardId: 1, due: earliest),
      Card(cardId: 2, due: now.add(const Duration(days: 1))),
    ]);

    expect(FSRS().setRootMode(2), isTrue);
    expect(FSRS().config.rootMode, 2);
    expect(FSRS().config.cards.length, 2);

    final RootEntry root = RootIndex.instance.ofWord(0)!;
    final Card? rootCard = FSRS().cardFor(0);
    expect(rootCard?.cardId, root.cardId);
    expect(rootCard!.due.isAtSameMomentAs(earliest), isTrue);
  });

  test('完全模式下单词读写都落到根卡', () {
    FSRS().config = _config(<Card>[Card(cardId: 0, due: DateTime.now())]);
    expect(FSRS().setRootMode(2), isTrue);

    final RootEntry root = RootIndex.instance.ofWord(1)!;
    expect(FSRS().isContained(1), isTrue);
    expect(FSRS().isContained(2), isFalse);
    expect(FSRS().learnedWordIds(), containsAll(<int>[0, 1]));

    final int before = FSRS().config.cards.length;
    FSRS().produceCard(1, forceRate: Rating.good);
    expect(FSRS().config.cards.length, before);
    expect(FSRS().config.cards.any((Card card) => card.cardId == root.cardId), isTrue);
    expect(FSRS().config.cards.any((Card card) => card.cardId == 1), isFalse);
  });

  test('兼容模式只给已在 FSRS 的同根词同步评分', () {
    FSRS().config = _config(<Card>[Card(cardId: 0, due: DateTime.now())], rootMode: 1);
    final RootEntry root = RootIndex.instance.ofWord(0)!;

    expect(FSRS().rootForReview(0)?.key, root.key);
    FSRS().produceRootCard(root, forceRate: Rating.good);
    expect(FSRS().isContained(0), isTrue);
    expect(FSRS().isContained(1), isFalse);
  });

  test('完全模式有卡片时不可退出，清空后可以退回', () {
    FSRS().config = _config(<Card>[Card(cardId: 0, due: DateTime.now())]);
    expect(FSRS().setRootMode(2), isTrue);

    expect(FSRS().setRootMode(0), isFalse);
    expect(FSRS().config.rootMode, 2);

    FSRS().clearCards();
    expect(FSRS().setRootMode(0), isTrue);
    expect(FSRS().config.rootMode, 0);
  });

  test('词库压缩时根卡不受 remap 影响', () {
    FSRS().config = _config(<Card>[
      Card(cardId: 0, due: DateTime.now()),
      Card(cardId: 2, due: DateTime.now()),
    ]);
    expect(FSRS().setRootMode(2), isTrue);

    FSRS().remapWordIds(<int, int>{2: 5});
    expect(FSRS().learnedWordIds(), containsAll(<int>[0, 1, 5]));
    expect(FSRS().learnedWordIds(), isNot(contains(2)));
  });
}