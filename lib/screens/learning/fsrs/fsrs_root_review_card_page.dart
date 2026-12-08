// 词根复习卡片页：词根作为记忆单位时的三种题型。
//
// 题型沿用既有编号（0 自评卡片 / 1 中译阿 / 2 阿译中），其中拼写（3）与听力（4）
// 没有词根级对应形式，退化为同方向的选择题；词库词根不足以出选项时退回自评卡片。

import 'dart:math';

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:arabic_learning/core/date_utils.dart' show dueDayText;
import 'package:arabic_learning/models/root.dart' show RootEntry;
import 'package:arabic_learning/services/fsrs.dart';
import 'package:arabic_learning/services/global_state.dart';
import 'package:arabic_learning/services/search.dart' show RootIndex;
import 'package:arabic_learning/widgets/flip_root_card.dart' show RootCardQuestion, showRootCardOverlay;
import 'package:arabic_learning/widgets/questions.dart' show ChoiceQuestions, TestItem;
import 'package:arabic_learning/widgets/shared.dart' show RevealableActionBar;

/// 为词根题生成选项文本（首项固定为正确答案，由调用方打乱前自行定位）。
///
/// 干扰项优先取首字母相同的词根，不足时再取任意词根；去重后仍不足 [count]
/// 时返回短列表，调用方据 `length < 2` 退回自评卡片。
List<String> buildRootOptions(RootEntry root, {required bool arabic, int count = 4, Random? rnd}) {
  final Random random = rnd ?? Random();
  final String target = arabic ? root.display : root.meaning;
  if (target.isEmpty) return const <String>[];
  final String firstLetter = root.display.isEmpty ? '' : root.display.substring(0, 1);
  final List<RootEntry> sameLetter = <RootEntry>[];
  final List<RootEntry> others = <RootEntry>[];
  for (final RootEntry entry in RootIndex.instance.entries) {
    if (entry.key == root.key) continue;
    final String text = arabic ? entry.display : entry.meaning;
    if (text.isEmpty) continue;
    if (firstLetter.isNotEmpty && entry.display.startsWith(firstLetter)) {
      sameLetter.add(entry);
    } else {
      others.add(entry);
    }
  }
  sameLetter.shuffle(random);
  others.shuffle(random);

  final List<String> options = <String>[target];
  for (final RootEntry entry in <RootEntry>[...sameLetter, ...others]) {
    if (options.length >= count) break;
    final String text = arabic ? entry.display : entry.meaning;
    if (options.contains(text)) continue;
    options.add(text);
  }
  if (options.length < 2) return const <String>[];
  options.shuffle(random);
  return options;
}

/// 词根复习页（[MainFSRSPage] 检测到卡片对应词根时使用）。
class FSRSRootReviewCardPage extends StatefulWidget {
  final RootEntry root;

  /// 触发本次复习的卡片 id（词根卡或同根词卡），用于逾期进度与强化记忆标记。
  final int cardId;
  final FSRS fsrs;
  final Random rnd;
  final VoidCallback onNext;
  final void Function(int cardId) onReviewed;

  const FSRSRootReviewCardPage({
    super.key,
    required this.root,
    required this.cardId,
    required this.fsrs,
    required this.rnd,
    required this.onNext,
    required this.onReviewed,
  });

  @override
  State<FSRSRootReviewCardPage> createState() => _FSRSRootReviewCardPageState();
}

class _FSRSRootReviewCardPageState extends State<FSRSRootReviewCardPage> {
  int? chosenIndex;
  bool choosed = false;
  final DateTime start = DateTime.now();
  DateTime? end;
  bool answered = false;

  /// 0 = 词根卡片自评；1 = 中译阿选择题；2 = 阿译中选择题。
  late final int testType;
  late final bool selfRated;
  late final List<String> options;
  late final int correctIndex;

  @override
  void initState() {
    super.initState();
    final FSRSConfig cfg = widget.fsrs.config;
    int type = cfg.selfEvaluate ? 0 : TestItem.pickType(cfg.reviewQuestionSections, widget.rnd);
    if (type == 3) type = 1;
    if (type == 4) type = 2;
    final bool arabic = type == 1;
    final List<String> built = type == 0 ? const <String>[] : buildRootOptions(widget.root, arabic: arabic, rnd: widget.rnd);
    // 词库词根过少无法出选项时退回自评卡片，避免出现只有正确答案的题。
    if (type != 0 && built.length < 2) {
      testType = 0;
      selfRated = true;
      options = const <String>[];
      correctIndex = -1;
      return;
    }
    testType = type;
    selfRated = type == 0;
    options = built;
    correctIndex = type == 0 ? -1 : built.indexOf(arabic ? widget.root.display : widget.root.meaning);
  }

  /// 当前词根/同根词的到期时间（兼容模式取任一已入组同根词）。
  DateTime? _dueDate() {
    final DateTime? direct = widget.fsrs.cardFor(widget.root.cardId)?.due;
    if (direct != null) return direct;
    for (final int wordId in widget.root.wordIds) {
      final DateTime? due = widget.fsrs.cardFor(wordId)?.due;
      if (due != null) return due;
    }
    return null;
  }

  String _hint() {
    final DateTime? due = _dueDate()?.toLocal();
    final String dueText = due == null ? "新词" : "${dueDayText(due)}逾期";
    return "$dueText${choosed ? " 用时: ${end!.difference(start).inMilliseconds}毫秒" : ""}";
  }

  /// 强化记忆循环：首次达到 good 以上只标记待确认，下次同词根再达到才提交。
  bool _deferSubmission(Rating rating) {
    if (!widget.fsrs.config.reinforceMemory) {
      widget.fsrs.clearReinforcePending();
      return false;
    }
    if (widget.fsrs.isReinforcePending(widget.root.cardId)) {
      widget.fsrs.clearReinforcePending();
      return rating.index < Rating.good.index;
    }
    if (rating.index >= Rating.good.index) {
      widget.fsrs.markReinforcePending(widget.root.cardId);
      return true;
    }
    return false;
  }

  void _submit({int? duration, bool? isCorrect, Rating? forceRate}) {
    if (_deferSubmission(forceRate ?? widget.fsrs.calculate(duration!, isCorrect!))) return;
    widget.fsrs.produceRootCard(widget.root, duration: duration, isCorrect: isCorrect, forceRate: forceRate);
    widget.onReviewed(widget.cardId);
  }

  bool _onChoiceSelected(int value) {
    if (answered) return false;
    answered = true;
    _reveal();
    context.read<Global>().updateLearningStreak();
    chosenIndex = value;
    final int duration = end!.difference(start).inMilliseconds;
    final bool correct = value == correctIndex;
    _submit(duration: duration, isCorrect: correct);
    return correct;
  }

  void _reveal() {
    setState(() {
      choosed = true;
      end = DateTime.now();
    });
  }

  Widget _bottomBar(MediaQueryData mediaQuery) {
    return RevealableActionBar(
      revealed: choosed,
      showTipButton: !selfRated,
      tipWidth: (value) => mediaQuery.size.width * 0.9 - mediaQuery.size.width * 0.5 * value,
      tipLabel: (value) => value == 0.0 ? "忘了？" : "详解",
      onTipClicked: () {
        showRootCardOverlay(context, widget.root);
        setState(() {
          choosed = true;
          end = DateTime.now();
        });
      },
      gapWidth: (value) => mediaQuery.size.width * 0.02 * value,
      gapHeight: clampDouble(mediaQuery.size.height * 0.1, 16.0, 72.0),
      nextThreshold: 0.3,
      nextWidth: (value) => mediaQuery.size.width * (selfRated ? 0.8 : 0.5) * value,
      nextIcon: Icon(Icons.arrow_downward),
      nextLabel: "下一题",
      onNextClicked: widget.onNext,
    );
  }

  @override
  Widget build(BuildContext context) {
    final MediaQueryData mediaQuery = MediaQuery.of(context);
    final Widget question;
    if (selfRated) {
      question = RootCardQuestion(
        root: widget.root,
        hint: _hint(),
        masked: !choosed,
        cardWidth: mediaQuery.size.width * 0.8,
        cardHeight: clampDouble(mediaQuery.size.height * 0.4, 150.0, 340.0),
        choices: const ["记得很清楚", "还记得", "回忆困难", "忘了"],
        onSelected: (value) {
          setState(() {
            choosed = true;
            chosenIndex = value;
            end = DateTime.now();
          });
          context.read<Global>().updateLearningStreak();
          final Rating rating = (const [Rating.easy, Rating.good, Rating.hard, Rating.again]).elementAt(value);
          _submit(forceRate: rating);
          return true;
        },
        bottomWidget: _bottomBar(mediaQuery),
      );
    } else {
      question = ChoiceQuestions(
        mainWord: testType == 1 ? widget.root.meaning : widget.root.display,
        choices: options,
        // 中译阿题面为中文，禁止音频，避免 TTS 朗读中文含义
        allowAudio: testType == 2,
        allowAnitmation: true,
        allowMultipleSelect: false,
        hint: _hint(),
        onSelected: _onChoiceSelected,
        bottomWidget: _bottomBar(mediaQuery),
      );
    }
    return Material(child: question);
  }
}