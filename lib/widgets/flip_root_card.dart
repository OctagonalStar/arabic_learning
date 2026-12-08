// 翻卡式词根卡片组件。
//
// 正面：词根字母（可发音）+ 词根释义（可遮挡）；反面：记忆状态与同根词列表，
// 点击词条打开对应单词卡片。词根卡片承担「三母/四母词根」作为一等记忆单位的
// 展示与复习入口，与 [FlipWordCard] 共享视觉语言与 token。
//
// 与 `overlays.dart` 之间存在循环 import（同 `kit.dart` 的先例），Dart 允许。

import 'package:arabic_learning/core/adaptive.dart' show AdaptiveScope;
import 'package:arabic_learning/models/dict.dart' show WordItem;
import 'package:arabic_learning/models/root.dart' show RootEntry;
import 'package:arabic_learning/services/favorites.dart' show RootFavoriteStore;
import 'package:arabic_learning/services/fsrs.dart' show FSRS;
import 'package:arabic_learning/services/tts.dart' show playTextToSpeech;
import 'package:arabic_learning/services/words.dart' show calculateButtonBoxLayout;
import 'package:arabic_learning/theme/tokens.dart' show AppMotion, AppRadius, AppSpacing;
import 'package:arabic_learning/theme/typography.dart' show arabicStyle;
import 'package:arabic_learning/widgets/flip_word_card.dart' show FlipCardMaskOverlay, FlipCardMemorySection;
import 'package:arabic_learning/widgets/kit.dart' show Button, ChooseButtons, TextContainer;
import 'package:arabic_learning/widgets/overlays.dart' show showSnackBar, showWordCardOverlay;
import 'package:arabic_learning/widgets/shared.dart' show ButtonLabel;
import 'package:fsrs/fsrs.dart' as fsrs;
import 'package:material_ui/material_ui.dart';

/// 词根翻卡。
///
/// [width] / [height] 为空时铺满父级约束（与 [FlipWordCard] 的用法一致）；
/// [masked] 用于复习时遮挡词根释义；[enableFlip] 为假时只展示传入的一面。
class FlipRootCard extends StatefulWidget {
  final RootEntry root;
  final double? width;
  final double? height;
  final bool masked;
  final bool enableFlip;
  final bool startOnBack;
  final VoidCallback? onFavoriteChanged;

  const FlipRootCard({
    super.key,
    required this.root,
    this.width,
    this.height,
    this.masked = false,
    this.enableFlip = true,
    this.startOnBack = false,
    this.onFavoriteChanged,
  });

  @override
  State<FlipRootCard> createState() => _FlipRootCardState();
}

class _FlipRootCardState extends State<FlipRootCard> {
  late bool _showBack = widget.startOnBack;

  /// 当前应展示的 FSRS 记录：完全模式取词根卡片，兼容模式取任一已在组内的同根词。
  fsrs.Card? _memoryCard() {
    final FSRS fsrsService = FSRS();
    if (fsrsService.config.rootMode == 2) return fsrsService.cardFor(widget.root.cardId);
    for (final WordItem word in widget.root.words) {
      if (fsrsService.isContained(word.id)) {
        final fsrs.Card? card = fsrsService.cardFor(word.id);
        if (card != null) return card;
      }
    }
    return null;
  }

  void _toggle() {
    if (!widget.enableFlip) return;
    setState(() {
      _showBack = !_showBack;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
      final double width = widget.width ?? (constraints.maxWidth.isFinite ? constraints.maxWidth : 320.0);
      final double height = widget.height ?? (constraints.maxHeight.isFinite ? constraints.maxHeight : 260.0);
      final double headerHeight = height * 0.28;
      final double hintHeight = height * 0.1;
      return ClipRRect(
        borderRadius: AppRadius.cardBorder,
        child: ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: Stack(
            children: [
              Column(
                children: [
                  _RootHeader(root: widget.root, width: width, height: headerHeight),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: AnimatedSwitcher(
                            duration: AppMotion.medium,
                            switchInCurve: AppMotion.standardCurve,
                            switchOutCurve: AppMotion.standardCurve,
                            child: _showBack
                                ? _RootBackBody(root: widget.root, memoryCard: _memoryCard())
                                : _RootFrontBody(root: widget.root),
                          ),
                        ),
                        Positioned.fill(
                          child: FlipCardMaskOverlay(masked: widget.masked),
                        ),
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: _toggle,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: hintHeight,
                    child: Center(
                      child: Text(
                        _showBack
                            ? '点击返回词根释义'
                            : (widget.masked ? '点击查看词根释义' : '点击查看同根词'),
                        style: textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                ],
              ),
              Positioned(
                top: AppSpacing.xxs,
                right: AppSpacing.xxs,
                child: _RootFavoriteStar(
                  rootKey: widget.root.key,
                  width: width,
                  onChanged: widget.onFavoriteChanged,
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

/// 顶部词根字母条：点击朗读词根字母。
class _RootHeader extends StatelessWidget {
  final RootEntry root;
  final double width;
  final double height;

  const _RootHeader({required this.root, required this.width, required this.height});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: Button(
        size: Size(width, height),
        icon: const Icon(Icons.volume_up, size: 24),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.card)),
        ),
        onPressed: () => playTextToSpeech(root.display),
        child: ButtonLabel(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              root.display,
              style: arabicStyle(context, base: Theme.of(context).textTheme.displayLarge),
            ),
          ),
        ),
      ),
    );
  }
}

/// 正面：词根释义 + 同根词数量。
class _RootFrontBody extends StatelessWidget {
  final RootEntry root;

  const _RootFrontBody({required this.root});

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              root.meaning,
              textAlign: TextAlign.center,
              style: textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '${root.words.length} 个同根词',
            style: textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// 反面：记忆状态 + 同根词列表（中文靠左、阿语靠右）。
class _RootBackBody extends StatelessWidget {
  final RootEntry root;
  final fsrs.Card? memoryCard;

  const _RootBackBody({required this.root, required this.memoryCard});

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final fsrs.Card? card = memoryCard;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (card != null) ...[
            FlipCardMemorySection(
              card: card,
              log: FSRS().logFor(card.cardId),
              scale: 1.0,
              gapXs: AppSpacing.xs,
              gapXxs: AppSpacing.xxs,
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          Row(
            children: [
              Icon(Icons.account_tree_outlined, size: 16, color: scheme.onSurfaceVariant),
              const SizedBox(width: AppSpacing.xxs),
              Text(
                '同根词 (${root.words.length})',
                style: textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxs),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              itemCount: root.words.length,
              separatorBuilder: (BuildContext context, int index) => const SizedBox(height: AppSpacing.xxs),
              itemBuilder: (BuildContext context, int index) => _RootWordTile(word: root.words[index]),
            ),
          ),
        ],
      ),
    );
  }
}

/// 同根词条目：小胶囊，左侧中文释义、右侧阿语词形，点击打开单词卡片。
class _RootWordTile extends StatelessWidget {
  final WordItem word;

  const _RootWordTile({required this.word});

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: AppRadius.controlBorder,
      child: InkWell(
        borderRadius: AppRadius.controlBorder,
        onTap: () => showWordCardOverlay(context, word),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  word.chinese,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(word.arabic, style: arabicStyle(context, base: textTheme.titleMedium)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 词根收藏星标（词根以归一化键存储，不随词库重排变化）。
class _RootFavoriteStar extends StatelessWidget {
  final String rootKey;
  final double width;
  final VoidCallback? onChanged;

  const _RootFavoriteStar({required this.rootKey, required this.width, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final bool favorited = RootFavoriteStore().contains(rootKey);
    final double iconSize = width * 0.16 > 28 ? 28 : width * 0.16;
    final double tapSize = iconSize + 12 < 32 ? 32 : iconSize + 12;
    return SizedBox(
      width: tapSize,
      height: tapSize,
      child: IconButton(
        padding: EdgeInsets.zero,
        iconSize: iconSize,
        tooltip: favorited ? '取消收藏词根' : '收藏词根',
        icon: Icon(
          favorited ? Icons.star : Icons.star_border,
          color: favorited ? Theme.of(context).colorScheme.primary : null,
        ),
        onPressed: () {
          RootFavoriteStore().toggle(rootKey);
          onChanged?.call();
        },
      ),
    );
  }
}

/// 词根卡片自评题：与 SelfRatingQuestion 对应，卡片替换为 [FlipRootCard]。
class RootCardQuestion extends StatelessWidget {
  final RootEntry root;
  final List<String> choices;
  final bool? Function(int) onSelected;
  final String? hint;
  final Widget? bottomWidget;
  final bool masked;
  final bool enableFlip;
  final double? cardWidth;
  final double? cardHeight;

  const RootCardQuestion({
    super.key,
    required this.root,
    required this.choices,
    required this.onSelected,
    this.hint,
    this.bottomWidget,
    this.masked = true,
    this.enableFlip = true,
    this.cardWidth,
    this.cardHeight,
  });

  @override
  Widget build(BuildContext context) {
    final MediaQueryData mediaQuery = MediaQuery.of(context);
    final int showingMode = calculateButtonBoxLayout(choices, AdaptiveScope.of(context));
    return Material(
      child: Center(
        child: Column(
          children: [
            if (hint != null) TextContainer(text: hint!, animated: true),
            Expanded(
              child: FlipRootCard(
                root: root,
                width: cardWidth,
                height: cardHeight,
                enableFlip: enableFlip,
                masked: masked,
              ),
            ),
            SizedBox(height: mediaQuery.size.height * 0.01),
            ChooseButtons(
              options: choices,
              settingShowingMode: showingMode,
              onSelected: onSelected,
              isShowAnimation: false,
              isSingleSelect: true,
              lockAfterSelect: true,
              onLockedTap: (int value) {
                showSnackBar(context, '该页面不允许多次选择');
              },
            ),
            SizedBox(height: mediaQuery.size.height * 0.01),
            ?bottomWidget,
            SizedBox(height: mediaQuery.size.height * 0.03),
          ],
        ),
      ),
    );
  }
}

/// 词根卡片浮层：详情页与同根词列表的只读入口。
Future<void> showRootCardOverlay(BuildContext context, RootEntry root) async {
  final MediaQueryData mediaQuery = MediaQuery.of(context);
  final double cardWidth = mediaQuery.size.width * 0.9 > 460 ? 460 : mediaQuery.size.width * 0.9;
  final double cardHeight = mediaQuery.size.height * 0.72 > 560 ? 560 : mediaQuery.size.height * 0.72;
  final bool reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  await showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: reduceMotion ? Duration.zero : AppMotion.medium,
    transitionBuilder: (BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
      final CurvedAnimation curved = CurvedAnimation(parent: animation, curve: AppMotion.standardCurve);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
    pageBuilder: (BuildContext context, Animation<double> progress, Animation<double> secondary) {
      return Center(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: FlipRootCard(
              root: root,
              enableFlip: true,
              startOnBack: true,
              width: cardWidth,
              height: cardHeight,
            ),
          ),
        ),
      );
    },
  );
}