// 词根模式下的复习路由：兼容模式遇到有词根的词改问词根题，评分回写到同根词。
import 'package:arabic_learning/models/dict.dart' show DictData, SourceItem, WordItem;
import 'package:arabic_learning/screens/learning/fsrs/fsrs_review_page.dart' show MainFSRSPage;
import 'package:arabic_learning/services/app_data.dart' show AppData;
import 'package:arabic_learning/services/fsrs.dart' show FSRS, FSRSConfig;
import 'package:arabic_learning/services/global_state.dart' show Global;
import 'package:arabic_learning/services/search.dart' show RootIndex;
import 'package:fsrs/fsrs.dart' show Card, Rating, ReviewLog, Scheduler;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:provider/provider.dart';

import '../helpers/test_env.dart';

const List<WordItem> _words = <WordItem>[
  WordItem(arabic: 'كتب', chinese: '写', explanation: '', className: '', id: 0, root: 'ك ت ب'),
  WordItem(arabic: 'كتاب', chinese: '书', explanation: '', className: '', id: 1, root: 'ك ت ب'),
  WordItem(arabic: 'قلم', chinese: '笔', explanation: '', className: '', id: 2, root: 'ق ل م'),
  WordItem(arabic: 'درس', chinese: '学习', explanation: '', className: '', id: 3, root: 'د ر س'),
  WordItem(arabic: 'بيت', chinese: '房子', explanation: '', className: '', id: 4, root: 'ب ي ت'),
];

/// 兼容模式，卡片指向第一个词条并按题面/选项需要提供调度器。
void _seed({required bool selfEvaluate, List<int> sections = const <int>[2]}) {
  FSRS().config = FSRSConfig(
    enabled: true,
    selfEvaluate: selfEvaluate,
    reviewQuestionSections: sections,
    scheduler: Scheduler(),
    rootMode: 1,
    cards: <Card>[Card(cardId: 0, due: DateTime.now().subtract(const Duration(days: 2)))],
    reviewLogs: <ReviewLog>[
      ReviewLog(cardId: 0, rating: Rating.good, reviewDateTime: DateTime.now()),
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
  });

  setUp(() {
    AppData().wordData = const DictData(words: _words, classes: <SourceItem>[]);
    RootIndex.instance.rebuild(_words);
  });

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ChangeNotifierProvider<Global>(
        create: (BuildContext context) => Global(),
        child: MaterialApp(home: MainFSRSPage(fsrs: FSRS())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(0, -700));
    await tester.pumpAndSettle();
  }

  testWidgets('自评模式下展示词根卡，评分写回同根词', (WidgetTester tester) async {
    _seed(selfEvaluate: true);
    final DateTime before = FSRS().cardFor(0)!.due;

    await pumpPage(tester);
    expect(find.text('ك ت ب'), findsOneWidget);
    // 词根释义既是卡面标题，也会出现在同根词条目的中文释义里。
    expect(find.text('写'), findsWidgets);
    expect(find.text('同根词 (2)'), findsOneWidget);
    expect(find.text('记得很清楚'), findsOneWidget);

    await tester.tap(find.text('记得很清楚'));
    await tester.pumpAndSettle();

    expect(FSRS().cardFor(0)!.due.isAfter(before), isTrue);
    expect(FSRS().config.cards.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('阿译中选择题以词根为题干、干扰项取其他词根', (WidgetTester tester) async {
    _seed(selfEvaluate: false);
    final DateTime before = FSRS().cardFor(0)!.due;

    await pumpPage(tester);
    expect(find.text('ك ت ب'), findsOneWidget);
    for (final String meaning in <String>['写', '笔', '学习', '房子']) {
      expect(find.text(meaning), findsOneWidget);
    }

    await tester.tap(find.text('写'));
    await tester.pumpAndSettle();

    expect(FSRS().cardFor(0)!.due.isAfter(before), isTrue);
    expect(tester.takeException(), isNull);
  });
}