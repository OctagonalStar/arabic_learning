// 单词卡片的编辑入口：在卡片背面作为按钮，改完即时刷新卡片。
import 'package:arabic_learning/models/dict.dart' show DictData, SourceItem, WordItem;
import 'package:arabic_learning/screens/learning/word_edit_page.dart' show WordEditPage;
import 'package:arabic_learning/services/app_data.dart' show AppData;
import 'package:arabic_learning/services/favorites.dart' show FavoriteStore;
import 'package:arabic_learning/services/global_state.dart' show Global;
import 'package:arabic_learning/widgets/flip_word_card.dart' show FlipWordCard;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../helpers/test_env.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const WordItem word = WordItem(
    arabic: 'كِتَابٌ',
    chinese: '书',
    explanation: '书本；书籍',
    className: '第一课',
    id: 2,
    root: 'ك ت ب',
    pos: 'Nominals',
    gender: true,
    categories: <String>['基础'],
  );

  setUpAll(() async {
    mockPathProvider();
    mockStorage(<String, Object>{});
    await AppData().init();
    if (AppData().isFirstStart) {
      await AppData().initStorageValue();
    }
  });

  setUp(() {
    FavoriteStore().clear();
    // 词条 id 是下标，所以补两条占位词，让待编辑词落在 id 2。
    AppData().wordData = const DictData(
      words: <WordItem>[
        WordItem(arabic: 'قَلَمٌ', chinese: '笔', explanation: '', className: '第一课', id: 0),
        WordItem(arabic: 'بَابٌ', chinese: '门', explanation: '', className: '第一课', id: 1),
        word,
      ],
      classes: <SourceItem>[],
    );
  });

  Future<void> pumpCard(
    WidgetTester tester, {
    bool enableFlip = true,
    bool masked = false,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ChangeNotifierProvider<Global>(
        create: (BuildContext context) => Global(),
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: FlipWordCard(
                word: word,
                width: 300,
                height: 300,
                enableFlip: enableFlip,
                masked: masked,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('浏览态卡片背面显示编辑按钮', (WidgetTester tester) async {
    await pumpCard(tester);
    expect(find.text('编辑单词'), findsNothing);

    await tester.tap(find.byType(FlipWordCard));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, '编辑单词'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('遮挡态卡片没有编辑入口', (WidgetTester tester) async {
    await pumpCard(tester, masked: true);
    await tester.tap(find.byType(FlipWordCard));
    await tester.pumpAndSettle();
    expect(find.text('编辑单词'), findsNothing);
  });

  testWidgets('不可翻卡的卡片没有编辑入口', (WidgetTester tester) async {
    await pumpCard(tester, enableFlip: false);
    expect(find.text('编辑单词'), findsNothing);
  });

  testWidgets('点击编辑按钮打开编辑页并预填当前词条', (WidgetTester tester) async {
    await pumpCard(tester);
    await tester.tap(find.byType(FlipWordCard));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '编辑单词'));
    await tester.pumpAndSettle();

    expect(find.byType(WordEditPage), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.widgetWithText(TextField, '书'), findsOneWidget);
  });

  testWidgets('保存后写回词库并刷新卡片', (WidgetTester tester) async {
    await pumpCard(tester);
    await tester.tap(find.byType(FlipWordCard));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '编辑单词'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, '书'), '书本');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(AppData().wordData.words[2].chinese, '书本');
    expect(AppData().wordData.words[2].id, 2);
    // 编辑后回到展开层：展开层与原位卡片都显示新释义。
    expect(find.text('书本'), findsWidgets);
    expect(find.text('书'), findsNothing);
  });
}
