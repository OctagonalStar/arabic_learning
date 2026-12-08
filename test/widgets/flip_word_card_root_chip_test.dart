// 单词卡「词根」芯片的反查入口：任何持有词根文本的词都必须能打开词根卡。
import 'package:arabic_learning/models/dict.dart' show DictData, SourceItem, WordItem;
import 'package:arabic_learning/services/app_data.dart';
import 'package:arabic_learning/services/fsrs.dart';
import 'package:arabic_learning/services/global_state.dart' show Global;
import 'package:arabic_learning/services/search.dart' show RootIndex;
import 'package:arabic_learning/widgets/flip_root_card.dart' show FlipRootCard;
import 'package:arabic_learning/widgets/flip_word_card.dart' show FlipWordCard;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../helpers/test_env.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const List<WordItem> words = <WordItem>[
    WordItem(arabic: 'كَتَبَ', chinese: '写', explanation: '', className: '第一课', id: 0, root: 'ك ت ب'),
    WordItem(arabic: 'كِتَاب', chinese: '书', explanation: '', className: '第一课', id: 1, root: 'ك ت ب'),
  ];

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
    AppData().wordData = const DictData(words: words, classes: <SourceItem>[]);
    RootIndex.instance.rebuild(words);
  });

  Future<void> pumpAndExpand(WidgetTester tester) async {
    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ChangeNotifierProvider<Global>(
        create: (BuildContext context) => Global(),
        child: MaterialApp(
          home: Scaffold(body: Center(child: FlipWordCard(word: words[0], width: 300, height: 360))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FlipWordCard));
    await tester.pumpAndSettle();
    expect(find.text('词根'), findsOneWidget);
  }

  testWidgets('展开单词卡后点词根芯片打开词根卡', (WidgetTester tester) async {
    await pumpAndExpand(tester);
    await tester.tap(find.text('词根'));
    await tester.pumpAndSettle();
    expect(find.byType(FlipRootCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('索引未就绪时按词库现场聚合，芯片不会变成死按钮', (WidgetTester tester) async {
    // 词库刚切换 / 索引还没重建的瞬间
    RootIndex.instance.clear();
    await pumpAndExpand(tester);

    await tester.tap(find.text('词根'));
    await tester.pumpAndSettle();
    expect(find.byType(FlipRootCard), findsOneWidget);
    expect(find.text('书'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}