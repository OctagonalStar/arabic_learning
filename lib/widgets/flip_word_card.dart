// 翻卡式单词卡片组件（项目中唯一的单词卡片实现）。
//
// 卡片由顶部“阿语 + 发音”按钮与主体组成，主体按使用场景切换布局：
// - 正面摘要（默认，词汇总览 / 查找网格单元同样复用）：中文 / 解释两行
//   彩色标签，按 flex 分配高度并由 FittedBox 等比缩小兜底；
// - 反面详情（翻卡后 / `startOnBack`）：中文与解释组成的释义区、词形信息
//   芯片网格、类别标签与归属课程页脚（一词多词库/多课程时逐行列出）；在给定
//   尺寸内一次性展示全部非空
//   字段，不滚动；字号等按可用宽高响应式放大，超大内容由等比缩小兜底
//   （详见 `_FlipCardDetailBody` 与 `_detailScale`）。
//
// `enableFlip` 为 true 时点击卡片展开：卡片从原位置移动到屏幕中心、放大并
// 绕 Y 轴翻转到反面，同时全屏遮罩由透明逐渐加深；再次点击卡片、点击遮罩或
// 系统返回均触发反向动画回到正面。`masked` 用于 FSRS 自评 / 学习场景遮挡
// 释义，翻卡即揭示全部详情。
//
// 过渡由单个有限 [AnimationController] 驱动（时长取 [AppMotion.mediumLong]），
// 可被 `pumpAndSettle` 收敛；`MediaQuery.disableAnimations`（减弱动态效果）
// 为 true 时跳过过渡直接显示 / 关闭。

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:arabic_learning/core/date_utils.dart' show dueDayText;
import 'package:arabic_learning/core/navigation.dart' show pushPage;
import 'package:arabic_learning/models/dict.dart' show WordItem;
import 'package:arabic_learning/models/root.dart' show RootEntry, buildRootEntry;
import 'package:arabic_learning/screens/learning/word_edit_page.dart' show WordEditPage;
import 'package:arabic_learning/services/app_data.dart' show AppData;
import 'package:arabic_learning/services/favorites.dart' show FavoriteStore;
import 'package:arabic_learning/services/fsrs.dart' show FSRS;
import 'package:arabic_learning/services/search.dart' show RootIndex, wordRoot;
import 'package:arabic_learning/widgets/flip_root_card.dart' show showRootCardOverlay;
import 'package:arabic_learning/widgets/overlays.dart' show showSnackBar;
import 'package:arabic_learning/services/memberships.dart' show WordMembership, WordMembershipIndex;
import 'package:arabic_learning/services/tts.dart' show playTextToSpeech;
import 'package:arabic_learning/theme/tokens.dart' show AppMotion, AppRadius, AppSemanticColors, AppSpacing;
import 'package:arabic_learning/theme/typography.dart' show arabicStyle, withoutColor;
import 'package:arabic_learning/widgets/kit.dart' show Button, CategoryChips;
import 'package:arabic_learning/widgets/shared.dart' show ButtonLabel;
import 'package:material_ui/material_ui.dart';
// fsrs 的 Card / State 与 Material / Flutter 同名类冲突，统一加前缀引用。
import 'package:fsrs/fsrs.dart' as fsrs;

/// 正面卡片底部提示文案（未遮挡释义）。
const String _expandHint = '点击查看更多信息';

/// 正面被遮挡释义时的底部提示文案。
const String _maskedHint = '点击查看释义';

/// 背面卡片底部提示文案。
const String _collapseHint = '点击卡片或空白处关闭';

/// 翻卡式单词卡片。
///
/// 正面显示中文与解释；点击后卡片移动到屏幕中心、放大并翻转到背面，以分组
/// 详情一次性展示该词的全部信息（归属课程仅在背面逐行列出，无滚动）。点击
/// 卡片 / 遮罩 / 系统返回可反向关闭。
///
/// [word] :单词数据
///
/// [width] :卡片宽度，默认屏幕宽度 * 0.9
///
/// [height] :卡片高度，默认屏幕高度 * 0.5
///
/// [enableFlip] :是否允许点击展开翻卡；false 时渲染为静态卡片（无提示行）
///
/// [masked] :遮住释义（FSRS 自评 / 学习卡）；`enableFlip` 为 true 时点击
/// 卡片翻面即揭示全部详情，为 false 时由调用方切换本参数完成揭示
///
/// [startOnBack] :直接以反面（全部详情）呈现，用于“详解”弹层等静态场景；
/// 此时视为静态卡片，不再触发翻卡
///
/// [onFavoriteChanged] :收藏状态变化后的回调（如列表页据此刷新过滤 / 移除
/// 卡片）；为空时只更新右上角星标自身。
class FlipWordCard extends StatefulWidget {
  final WordItem word;
  final double? width;
  final double? height;
  final bool enableFlip;
  final bool masked;
  final bool startOnBack;
  final VoidCallback? onFavoriteChanged;

  /// 该词的全部归属（词库名 › 课程名）。为空时自动查询全局反查索引，
  /// 仍为空再回退到旧的单值 [WordItem.className]。
  final List<WordMembership>? memberships;

  const FlipWordCard({
    super.key,
    required this.word,
    this.width,
    this.height,
    this.enableFlip = true,
    this.masked = false,
    this.startOnBack = false,
    this.memberships,
    this.onFavoriteChanged,
  });

  @override
  State<FlipWordCard> createState() => _FlipWordCardState();
}

class _FlipWordCardState extends State<FlipWordCard> {
  /// 正面卡片的定位锚点：展开时据此取得源矩形。
  final GlobalKey _cardKey = GlobalKey();

  /// 展开层打开期间隐藏原位卡片，避免与展开层卡片重影。
  bool _expanded = false;

  /// 本地词条副本：编辑页返回后就地替换，无需父级重建（网格多在不监听 Global 的 State 里）。
  late WordItem _word = widget.word;

  @override
  void didUpdateWidget(FlipWordCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.word, widget.word)) _word = widget.word;
  }

  /// 解析该词的全部归属：外部传入优先，其次全局反查索引，最后回退旧单值 className。
  List<WordMembership> get _memberships {
    final List<WordMembership> resolved =
        widget.memberships ?? WordMembershipIndex.instance.of(_word.id);
    if (resolved.isNotEmpty) return resolved;
    if (_word.className.isNotEmpty) {
      return <WordMembership>[
        WordMembership(source: '', course: _word.className),
      ];
    }
    return const <WordMembership>[];
  }

  @override
  Widget build(BuildContext context) {
    final MediaQueryData mediaQuery = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // 显式宽高始终优先；未显式指定时，高度优先填满父级给出的有界高度
        // （如 `Expanded` 中的题目区），仅在高度无界时回退屏幕高度的一半。
        final double useWidth = widget.width ?? mediaQuery.size.width * 0.9;
        final double useHeight = widget.height ??
            (constraints.hasBoundedHeight
                ? constraints.maxHeight
                : mediaQuery.size.height * 0.5);

        // startOnBack 已直接呈现全部详情，属静态展示，不参与翻卡交互。
        if (widget.startOnBack) {
          return SizedBox(
            key: _cardKey,
            width: useWidth,
            height: useHeight,
            child: _FlipCardSurface(
              word: _word,
              width: useWidth,
              height: useHeight,
              showBack: true,
              masked: widget.masked,
              memberships: _memberships,
              onFavoriteChanged: widget.onFavoriteChanged,
            ),
          );
        }

        final Widget card = SizedBox(
          key: _cardKey,
          width: useWidth,
          height: useHeight,
          child: _FlipCardSurface(
            word: _word,
            width: useWidth,
            height: useHeight,
            showBack: false,
            memberships: _memberships,
            // 展开期间原位卡片整体透明，不再绘制遮挡层，避免读屏 / 测试树里
            // 残留第二份“释义已隐藏”。
            masked: widget.masked && !_expanded,
            hintText: widget.enableFlip
                ? (widget.masked ? _maskedHint : _expandHint)
                : null,
            onFavoriteChanged: widget.onFavoriteChanged,
          ),
        );

        if (!widget.enableFlip) return card;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _open(context),
          // 展开期间原位卡片不再参与语义树，避免读屏重复播报。
          child: ExcludeSemantics(
            excluding: _expanded,
            child: Opacity(
              opacity: _expanded ? 0.0 : 1.0,
              child: card,
            ),
          ),
        );
      },
    );
  }

  /// 记录源矩形后打开展开层；展开层自身驱动移动 / 放大 / 翻转 / 遮罩动画。
  Future<void> _open(BuildContext context) async {
    if (_expanded) return;
    // 展开词卡即离开检索输入场景：先收起输入法并清除输入框焦点，
    // 否则弹层关闭后焦点回到输入框会让 IME 自动重新弹出。
    FocusManager.instance.primaryFocus?.unfocus();
    final RenderBox? box = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Rect sourceRect = box.localToGlobal(Offset.zero) & box.size;
    final bool reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    setState(() {
      _expanded = true;
    });
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      // 遮罩由展开层自绘（需随动画加深），路由自带 barrier 保持透明。
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (BuildContext dialogContext, Animation<double> animation, Animation<double> secondaryAnimation) {
        return _FlipWordCardOverlay(
          word: _word,
          masked: widget.masked,
          memberships: _memberships,
          sourceRect: sourceRect,
          reduceMotion: reduceMotion,
          onFavoriteChanged: widget.onFavoriteChanged,
          onWordChanged: (WordItem updated) => setState(() => _word = updated),
          onCloseCompleted: _onOverlayClosed,
        );
      },
    );
    if (!mounted || !_expanded) return;
    setState(() {
      _expanded = false;
    });
  }

  /// 反向动画结束后由展开层回调，先恢复原位卡片再 pop，避免闪帧。
  void _onOverlayClosed() {
    if (!mounted || !_expanded) return;
    setState(() {
      _expanded = false;
    });
  }
}

/// 卡片本体：顶部阿语发音按钮 + 信息区 + 可选提示行。
///
/// 信息区渲染 [WordCardInfoRow] 组成的正面摘要或 [_FlipCardDetailBody] 详情；
/// [masked] 时在信息区叠加毛玻璃遮挡层。
class _FlipCardSurface extends StatelessWidget {
  final WordItem word;
  final double width;
  final double height;
  final bool showBack;
  final bool masked;
  final String? hintText;
  final List<WordMembership> memberships;
  final VoidCallback? onFavoriteChanged;
  final VoidCallback? onEdit;

  const _FlipCardSurface({
    required this.word,
    required this.width,
    required this.height,
    required this.showBack,
    required this.memberships,
    this.masked = false,
    this.hintText,
    this.onFavoriteChanged,
    this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    // 有提示行时信息区占 0.6，静态卡没有提示行则占 0.7，避免底部留白。
    final double bodyShare = hintText == null ? 0.7 : 0.6;
    final Widget body = showBack
        ? _FlipCardDetailBody(word: word, memberships: memberships, onEdit: onEdit)
        : _FlipCardFrontBody(word: word, width: width);
    return ClipRRect(
      borderRadius: AppRadius.cardBorder,
      child: ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Column(
              children: [
                WordCardArabicButton(word: word, width: width, height: height * 0.3),
                Expanded(
                  child: SizedBox(
                    width: width,
                    height: height * bodyShare,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        body,
                        FlipCardMaskOverlay(masked: masked),
                      ],
                    ),
                  ),
                ),
                if (hintText != null)
                  SizedBox(
                    width: width,
                    height: height * 0.1,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            hintText!,
                            style: textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            // 收藏星标：纯叠加层，不改变 Column 内既有子元素的位置与尺寸。
            Positioned(
              top: AppSpacing.xxs,
              right: AppSpacing.xxs,
              child: _FavoriteStarButton(
                wordId: word.id,
                width: width,
                onChanged: onFavoriteChanged,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 卡片右上角收藏星标。
///
/// 直接读写全局单例 [FavoriteStore]（[FavoriteStore.contains] 为 O(1)）；点击
/// 只切换收藏状态并回调 [onChanged]，内层按钮在手势竞争中优先于外层卡片的
/// 翻卡 [GestureDetector]，不会触发展开。尺寸随卡片宽度收缩，120 见方的网格
/// 单元内也不会溢出。
class _FavoriteStarButton extends StatefulWidget {
  final int wordId;
  final double width;
  final VoidCallback? onChanged;

  const _FavoriteStarButton({
    required this.wordId,
    required this.width,
    this.onChanged,
  });

  @override
  State<_FavoriteStarButton> createState() => _FavoriteStarButtonState();
}

class _FavoriteStarButtonState extends State<_FavoriteStarButton> {
  void _toggle() {
    FavoriteStore().toggle(widget.wordId);
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool favorited = FavoriteStore().contains(widget.wordId);
    return _CardCornerIconButton(
      icon: favorited ? Icons.star : Icons.star_border,
      tooltip: favorited ? "取消收藏" : "收藏",
      color: favorited ? scheme.primary : scheme.onSurfaceVariant,
      width: widget.width,
      onPressed: _toggle,
    );
  }
}

/// 卡片右上角图标按钮（当前仅收藏星标使用）。
///
/// 图标随卡片宽度缩放（120 宽约 19px，大卡封顶 28px）；点按区域不小于 32px，
/// 保证小卡片上仍有可用的点按尺寸。内层按钮在手势竞争中优先于外层卡片的
/// 翻卡 [GestureDetector]，不会触发展开。
class _CardCornerIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final double width;
  final VoidCallback onPressed;

  const _CardCornerIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.width,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final double iconSize = math.min(28.0, width * 0.16);
    final double tapSize = math.max(32.0, iconSize + 12.0);
    return SizedBox(
      width: tapSize,
      height: tapSize,
      child: IconButton(
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        iconSize: iconSize,
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: iconSize, color: color),
      ),
    );
  }
}

/// 正面摘要：仅中文与解释（归属信息只出现在反面详情）。
///
/// 所有行按 flex 分配高度且内容经 FittedBox 缩放，任意卡片尺寸下都不溢出。
class _FlipCardFrontBody extends StatelessWidget {
  final WordItem word;
  final double width;

  const _FlipCardFrontBody({required this.word, required this.width});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final Color labelOdd = scheme.primaryContainer;
    final Color labelEven = scheme.secondaryContainer;
    final double labelWidth = width * 0.2;
    return Column(
      children: [
        Expanded(
          flex: 3,
          child: WordCardInfoRow(
            label: "中文", value: word.chinese, labelWidth: labelWidth,
            labelColor: labelOdd, labelStyle: textTheme.bodyLarge, valueStyle: textTheme.headlineSmall),
        ),
        const Divider(height: 0),
        Expanded(
          flex: 5,
          child: WordCardInfoRow(
            label: "解释", value: word.explanation, labelWidth: labelWidth,
            labelColor: labelEven, labelStyle: textTheme.titleMedium, valueStyle: textTheme.bodyLarge, expandValue: true,
            labelRadius: BorderRadius.only(bottomLeft: Radius.circular(AppRadius.card))),
        ),
      ],
    );
  }
}

/// 反面（详情）主体：无滚动容器，在给定尺寸内一次性呈现全部非空字段。
///
/// 排版不沿用正面的“标签列 + 值列”信息行，而是分组卡片式 UX：
/// - 释义区：中文最醒目（headlineSmall 加粗），解释为可读段落；
/// - 词形信息：自适应 [Wrap] 的紧凑“标签 / 值”芯片网格（词根、词性、复数、
///   阴阳性、现在式、动名词，逐项判空）；
/// - 类别：标签 chips；页脚：归属课程（一条归属一行，逐行列出）。
///
/// 所有元素的字号 / 图标 / 内边距 / 间距先按下述缩放因子 [scale] 显式放大，
/// 再按固有尺寸布局（宽度锁定为可用宽度，保证文本正常换行），最后由
/// [FittedBox] 整体等比缩小以适配可用高度：宁可缩小也不滚动 / 溢出。
///
/// [scale] 由信息区可用宽高推导（见 [_detailScale]），小尺寸下为 1.0 保持
/// 现状，大屏 / 展开后的大卡片上明显放大；系统 `textScaler` 会在放大后的
/// 字号上继续叠加，不覆盖用户的无障碍文字缩放。
/// 打开词根卡：优先用索引，索引缺失时按当前词库现场聚合。
///
/// 索引只在 `BKSearch.rebuild` 时重建，测试或词典刚切换的瞬间可能还没跟上；
/// 这种时候芯片如果是死按钮，看起来就像「词根反查没了」。
void _openRootCard(BuildContext context, WordItem word) {
  final RootEntry? root = _resolveRoot(word);
  if (root == null) {
    showSnackBar(context, '该词根暂时没有可展示的同根词');
    return;
  }
  showRootCardOverlay(context, root);
}

RootEntry? _resolveRoot(WordItem word) {
  final RootEntry? indexed = RootIndex.instance.ofWord(word.id);
  if (indexed != null) return indexed;
  final String key = wordRoot(word);
  if (key.length < 2) return null;
  final RootEntry? cached = RootIndex.instance.byKey(key);
  if (cached != null) return cached;
  final List<WordItem> siblings = <WordItem>[
    for (final WordItem other in AppData().wordData.words)
      if (other.root.isNotEmpty && wordRoot(other) == key) other,
  ];
  return buildRootEntry(key, siblings);
}

class _FlipCardDetailBody extends StatelessWidget {
  final WordItem word;
  final List<WordMembership> memberships;
  final VoidCallback? onEdit;

  const _FlipCardDetailBody({required this.word, required this.memberships, this.onEdit});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double scale = _detailScale(constraints);
        final double gapXs = AppSpacing.xs * scale;
        final double gapXxs = AppSpacing.xxs * scale;
        final List<Widget> morphChips = <Widget>[];
        if (word.root.isNotEmpty) {
          morphChips.add(_FlipCardMorphChip(
            label: "词根",
            value: word.root,
            isArabic: true,
            scale: scale,
            onTap: () => _openRootCard(context, word),
          ));
        }
        if (word.pos.isNotEmpty) {
          morphChips.add(_FlipCardMorphChip(label: "词性", value: _wordPosLabel(word.pos), scale: scale));
        }
        if (word.plural.isNotEmpty) {
          morphChips.add(_FlipCardMorphChip(label: "复数", value: word.plural, isArabic: true, scale: scale));
        }
        if (word.gender != null) {
          morphChips.add(_FlipCardMorphChip(label: "阴阳性", value: word.gender! ? "阳性" : "阴性", scale: scale));
        }
        if (word.present.isNotEmpty) {
          morphChips.add(_FlipCardMorphChip(label: "现在式", value: word.present, isArabic: true, scale: scale));
        }
        if (word.masdar.isNotEmpty) {
          morphChips.add(_FlipCardMorphChip(label: "动名词", value: word.masdar, isArabic: true, scale: scale));
        }

        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: constraints.maxWidth,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.sm * scale,
                gapXs,
                AppSpacing.sm * scale,
                AppSpacing.sm * scale,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── 释义区：中文最醒目，解释为可读段落 ──
                  if (word.chinese.isNotEmpty)
                    Text(
                      word.chinese,
                      style: _scaledTextStyle(
                        textTheme.headlineSmall,
                        scale,
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (word.explanation.isNotEmpty) ...[
                    if (word.chinese.isNotEmpty) SizedBox(height: gapXxs),
                    Text(
                      word.explanation,
                      style: _scaledTextStyle(textTheme.bodyMedium, scale, color: scheme.onSurfaceVariant),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  // ── 词形信息区：自适应换行的芯片网格 ──
                  if (morphChips.isNotEmpty) ...[
                    SizedBox(height: gapXs),
                    _FlipCardSectionLabel(icon: Icons.spellcheck, label: "词形信息", scale: scale),
                    SizedBox(height: gapXs),
                    Wrap(
                      spacing: gapXs,
                      runSpacing: gapXs,
                      children: morphChips,
                    ),
                  ],
                  // ── 类别标签 ──
                  if (word.categories.isNotEmpty) ...[
                    SizedBox(height: gapXs),
                    _FlipCardSectionLabel(icon: Icons.sell_outlined, label: "类别", scale: scale),
                    SizedBox(height: gapXs),
                    CategoryChips(categories: word.categories, dense: true, scale: scale),
                  ],
                  // ── 记忆状态（FSRS 有该词记录时才出现，无记录不占位） ──
                  _buildMemorySection(context, scale, gapXs, gapXxs),
                  // ── 页脚：归属课程（可能跨多词库 / 多课程） ──
                  if (memberships.isNotEmpty) ...[
                    SizedBox(height: gapXs),
                    _FlipCardSectionLabel(
                      icon: Icons.menu_book_outlined,
                      label: "归属课程",
                      scale: scale,
                    ),
                    SizedBox(height: gapXxs),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        for (final WordMembership membership in memberships)
                          Padding(
                            padding: EdgeInsets.only(bottom: gapXxs),
                            child: Container(
                              width: double.infinity,
                              padding: EdgeInsets.symmetric(
                                horizontal: gapXs,
                                vertical: gapXxs,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                borderRadius: BorderRadius.circular(AppRadius.control * scale),
                              ),
                              child: Text(
                                membership.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.end,
                                style: _scaledTextStyle(
                                  textTheme.labelMedium,
                                  scale,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  // ── 编辑入口：只在可翻卡的浏览态出现（学习 / 答案卡不传） ──
                  if (onEdit != null) ...[
                    SizedBox(height: gapXs),
                    Button(
                      onPressed: onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 18.0),
                      padding: EdgeInsets.symmetric(horizontal: gapXs, vertical: gapXxs),
                      child: const Text("编辑单词"),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 记忆状态区：FSRS 中有该词的卡片记录时才渲染，否则完全省略。
  ///
  /// 懒读全局单例 [FSRS]（非监听，不参与重建）；
  /// 与其它分组一样按 [scale] 放大后由外层 [FittedBox] 兜底。
  Widget _buildMemorySection(BuildContext context, double scale, double gapXs, double gapXxs) {
    final fsrs.Card? card = FSRS().cardFor(word.id);
    if (card == null) return const SizedBox.shrink();
    return FlipCardMemorySection(
      card: card,
      log: FSRS().logFor(word.id),
      scale: scale,
      gapXs: gapXs,
      gapXxs: gapXxs,
    );
  }
}

/// 反面详情缩放的参考宽度：内容正常换行的基准卡片宽度。
const double _detailScaleBaseWidth = 360.0;

/// 反面详情缩放的参考高度：满字段内容在 `scale = 1` 时的典型固有高度。
///
/// 仅当信息区高度超过该值时才会真正放大，避免在高度受限的小卡上放大后被
/// [FittedBox] 原样缩回（无收益）。
const double _detailScaleBaseHeight = 260.0;

/// 反面详情缩放因子的下限 / 上限。
const double _detailScaleMin = 1.0;
const double _detailScaleMax = 2.0;

/// 由反面信息区的可用宽高推导内容缩放因子。
///
/// `s = clamp(min(maxWidth / 360, maxHeight / 260), 1.0, 2.0)`：
/// 宽高任一方向不足都会限制放大，小尺寸保持 1.0；仅在宽高都有界时生效，
/// 无界约束回退 1.0。放大后的内容由外层 [FittedBox]（scaleDown）兜底，
/// 保证不溢出、不滚动。
double _detailScale(BoxConstraints constraints) {
  if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
    return _detailScaleMin;
  }
  final double raw = math.min(
    constraints.maxWidth / _detailScaleBaseWidth,
    constraints.maxHeight / _detailScaleBaseHeight,
  );
  return raw.clamp(_detailScaleMin, _detailScaleMax).toDouble();
}

/// 显式按 [scale] 放大 [base] 语义角色的字号，并可覆盖颜色 / 字重。
///
/// 不替换 `MediaQuery.textScaler`：系统无障碍文字缩放会在放大后的字号上
/// 继续叠加生效；[base] 未声明字号时回退 14.0。
TextStyle _scaledTextStyle(
  TextStyle? base,
  double scale, {
  Color? color,
  FontWeight? fontWeight,
}) {
  final TextStyle style = base ?? const TextStyle();
  return style.copyWith(
    fontSize: (style.fontSize ?? 14.0) * scale,
    color: color ?? style.color,
    fontWeight: fontWeight ?? style.fontWeight,
  );
}

/// 详情分组标题：主题色小图标 + 小标签，随 [scale] 放大。
class _FlipCardSectionLabel extends StatelessWidget {
  final IconData icon;
  final String label;
  final double scale;

  const _FlipCardSectionLabel({required this.icon, required this.label, this.scale = 1.0});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14.0 * scale, color: scheme.primary),
        SizedBox(width: AppSpacing.xxs * scale),
        Text(
          label,
          style: _scaledTextStyle(
            textTheme.labelSmall,
            scale,
            color: scheme.primary,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}

/// 词形信息（词根 / 词性 / 复数 / 阴阳性 / 现在式 / 动名词）相对详情正文的
/// 字号放大系数：这些字段是学习者最需要看清的信息，统一放大 50%。
const double _morphTextBoost = 1.5;

/// 词形信息芯片：上标签 / 下值的小型信息块；值过长时以省略号兜底。
///
/// 字号 / 内边距 / 圆角 / 边框随 [scale] 放大，系统 `textScaler` 仍会叠加。
/// 其中标签与值额外乘以 [_morphTextBoost]（+50%），使词根 / 复数 / 现在式 /
/// 动名词等词形信息比说明性文字更醒目。
class _FlipCardMorphChip extends StatelessWidget {
  final String label;
  final String value;
  final bool isArabic;
  final double scale;

  /// 非空时芯片可点击（例如词根芯片打开词根卡片）。
  final VoidCallback? onTap;

  const _FlipCardMorphChip({
    required this.label,
    required this.value,
    this.isArabic = false,
    this.scale = 1.0,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final double textScale = scale * _morphTextBoost;
    final TextStyle valueStyle = _scaledTextStyle(textTheme.labelLarge, textScale, color: scheme.onSurface);
    final Widget chip = Container(
      padding: EdgeInsets.symmetric(horizontal: AppSpacing.xs * scale, vertical: AppSpacing.xxs * textScale),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.control * scale),
        border: Border.all(color: scheme.outlineVariant, width: scale),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: _scaledTextStyle(textTheme.labelSmall, textScale, color: scheme.onSurfaceVariant),
              ),
              if (onTap != null) ...[
                SizedBox(width: AppSpacing.xxs * scale),
                Icon(Icons.open_in_new, size: 10 * scale, color: scheme.onSurfaceVariant),
              ],
            ],
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: isArabic ? arabicStyle(context, base: valueStyle) : valueStyle,
          ),
        ],
      ),
    );
    if (onTap == null) return chip;
    return GestureDetector(onTap: onTap, child: chip);
  }
}

/// 反面「记忆状态」区：难度 / 可提取率 / 下次复习三枚等高紧凑数值块 + 一行最近复习。
///
/// 仅在 FSRS 存在该词的卡片时由 [_FlipCardDetailBody] 挂载，无记录完全不占位。
/// 布局刻意横向紧凑（三块并排 + 单行摘要），避免推高详情列总高导致整卡缩小。
/// 颜色语义：
/// - 评分 再来=错误色 / 困难=警告色 / 一般=主题色 / 简单=成功色；
/// - 难度 ≤4.5=成功色 / ≤7=警告色 / >7=错误色（越低越轻松）；
/// - 可提取率 ≥0.9=成功色 / ≥0.7=警告色 / <0.7=错误色（0.9 为 FSRS 默认目标保持率）；
/// - 逾期用错误色提示。均经主题扩展 [AppSemanticColors] 保证亮暗主题均可读。
class FlipCardMemorySection extends StatelessWidget {
  final fsrs.Card card;
  final fsrs.ReviewLog? log;
  final double scale;

  /// 已按 [scale] 预乘的区块间距（与详情列其它分组共用同一节奏）。
  final double gapXs;
  final double gapXxs;

  const FlipCardMemorySection({
    super.key,
    required this.card,
    required this.log,
    required this.scale,
    required this.gapXs,
    required this.gapXxs,
  });

  /// 评分 → 中文标签。
  String _ratingLabel(fsrs.Rating rating) {
    switch (rating) {
      case fsrs.Rating.again: return "重来";
      case fsrs.Rating.hard: return "困难";
      case fsrs.Rating.good: return "一般";
      case fsrs.Rating.easy: return "简单";
    }
  }

  /// 评分 → 语义色（主题扩展缺色时回退主题色）。
  Color _ratingColor(fsrs.Rating rating, AppSemanticColors semantic, ColorScheme scheme) {
    switch (rating) {
      case fsrs.Rating.again: return semantic.error;
      case fsrs.Rating.hard: return semantic.warning;
      case fsrs.Rating.good: return scheme.primary;
      case fsrs.Rating.easy: return semantic.success;
    }
  }

  /// 难度 → 语义色：越低越轻松（≤4.5 成功 / ≤7 警告 / >7 错误）。
  Color? _difficultyColor(double? difficulty, AppSemanticColors semantic) {
    if (difficulty == null) return null;
    if (difficulty <= 4.5) return semantic.success;
    if (difficulty <= 7.0) return semantic.warning;
    return semantic.error;
  }

  /// 可提取率 → 语义色：≥0.9 成功 / ≥0.7 警告 / <0.7 错误
  /// （0.9 为 FSRS 默认目标保持率，低于阈值越远越危险）。
  Color? _retrievabilityColor(double? retrievability, AppSemanticColors semantic) {
    if (retrievability == null) return null;
    if (retrievability >= 0.9) return semantic.success;
    if (retrievability >= 0.7) return semantic.warning;
    return semantic.error;
  }

  /// 极简日期格式化（yyyy-MM-dd），不引入 intl。
  String _formatDate(DateTime d) {
    final String m = d.month.toString().padLeft(2, '0');
    final String day = d.day.toString().padLeft(2, '0');
    return "${d.year}-$m-$day";
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final AppSemanticColors semantic =
        Theme.of(context).extension<AppSemanticColors>() ?? AppSemanticColors.of(scheme);
    final DateTime now = DateTime.now();
    final double? retrievability = FSRS().retrievabilityFor(card.cardId);

    // 三枚数值块：难度 / 可提取率 / 下次复习；空值以「—」占位保持对齐。
    final List<(String, String, Color?, String?)> stats = <(String, String, Color?, String?)>[
      ("难度", card.difficulty?.toStringAsFixed(1) ?? "—",
          _difficultyColor(card.difficulty, semantic), null),
      ("可提取率", retrievability != null ? "${(retrievability * 100).round()}%" : "—",
          _retrievabilityColor(retrievability, semantic), null),
      ("下次复习", dueDayText(card.due, now: now),
          card.due.isBefore(now) ? semantic.error : null, _formatDate(card.due)),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FlipCardSectionLabel(icon: Icons.insights_outlined, label: "记忆状态", scale: scale),
        SizedBox(height: gapXxs),
        // IntrinsicHeight + stretch：三块以最高者（含绝对日期小注）为准严格等高，
        // 内容各自顶部对齐，不使用固定像素高度。
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < stats.length; i++) ...[
                if (i > 0) SizedBox(width: gapXxs),
                Expanded(
                  child: _memoryTile(
                    label: stats[i].$1,
                    value: stats[i].$2,
                    valueColor: stats[i].$3,
                    hint: stats[i].$4,
                    scheme: scheme,
                    textTheme: textTheme,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (log != null) ...[
          SizedBox(height: gapXxs),
          // 最近一次复习：彩色评分 + 日期（+ 可选用时），单行省略兜底。
          Text.rich(
            TextSpan(
              children: <InlineSpan>[
                TextSpan(text: "上次复习："),
                TextSpan(
                  text: _ratingLabel(log!.rating),
                  style: TextStyle(color: _ratingColor(log!.rating, semantic, scheme), fontWeight: FontWeight.bold),
                ),
                TextSpan(text: " · ${_formatDate(log!.reviewDateTime)}"),
                if (log!.reviewDuration != null && log!.reviewDuration! > 0)
                  TextSpan(text: " · 用时 ${(log!.reviewDuration! / 1000).toStringAsFixed(1)} 秒"),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _scaledTextStyle(
              textTheme.labelSmall,
              scale,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  /// 单枚数值块：上小标签 / 下主值（+ 可选灰值小注），样式与词形芯片同族。
  Widget _memoryTile({
    required String label,
    required String value,
    required Color? valueColor,
    required String? hint,
    required ColorScheme scheme,
    required TextTheme textTheme,
  }) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: AppSpacing.xs * scale, vertical: AppSpacing.xxs * scale),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.control * scale),
        border: Border.all(color: scheme.outlineVariant, width: scale),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _scaledTextStyle(textTheme.labelSmall, scale, color: scheme.onSurfaceVariant),
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _scaledTextStyle(
              textTheme.labelMedium,
              scale,
              color: valueColor ?? scheme.onSurface,
              fontWeight: FontWeight.bold,
            ),
          ),
          if (hint != null)
            Text(
              hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _scaledTextStyle(textTheme.labelSmall, scale, color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

/// 释义遮挡层：毛玻璃 + 锁图标，由 [masked] 参数驱动、无本地状态。
///
/// 自身不拦截点击，翻卡展开仍由外层卡片手势处理；`masked` 变化时 blur 与
/// 文案随 [AppMotion.extraLong1] 淡入 / 淡出。
class FlipCardMaskOverlay extends StatelessWidget {
  final bool masked;

  const FlipCardMaskOverlay({super.key, required this.masked});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: masked ? 1.0 : 0.0, end: masked ? 1.0 : 0.0),
      duration: AppMotion.extraLong1,
      curve: AppMotion.standardCurve,
      builder: (BuildContext context, double value, Widget? child) {
        if (value <= 0.001) return const SizedBox.shrink();
        return IgnorePointer(
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(bottom: Radius.circular(AppRadius.card)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 14.0 * value, sigmaY: 14.0 * value),
                  child: ColoredBox(color: scheme.surface.withValues(alpha: 0.5 * value)),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.lock_outline,
                        size: 20.0,
                        color: scheme.onSurfaceVariant.withValues(alpha: value),
                      ),
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        "释义已隐藏",
                        style: textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant.withValues(alpha: value),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 卡片内的双栏信息行：左侧标签容器 + 右侧内容，供正面摘要使用。
///
/// [labelStyle] / [valueStyle] 为语义文本角色；省略时分别回退
/// `bodyLarge` / `titleMedium`。
class WordCardInfoRow extends StatelessWidget {
  final String label;
  final String value;
  final double labelWidth;
  final Color labelColor;
  final double? height;
  final TextStyle? labelStyle;
  final TextStyle? valueStyle;
  final bool isArabicValue;
  final bool expandValue;
  final BorderRadius? labelRadius;

  const WordCardInfoRow({
    super.key,
    required this.label,
    required this.value,
    required this.labelWidth,
    required this.labelColor,
    this.height,
    this.labelStyle,
    this.valueStyle,
    this.isArabicValue = false,
    this.expandValue = false,
    this.labelRadius,
  });

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    final TextStyle resolvedValueStyle = valueStyle ?? textTheme.titleMedium!;
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: labelWidth,
            decoration: BoxDecoration(
              color: labelColor,
              borderRadius: labelRadius,
            ),
            alignment: Alignment.center,
            child: ClipRect(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4.0),
                  child: Text(label, style: labelStyle ?? textTheme.bodyLarge),
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: ClipRect(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8.0),
                  child: expandValue
                    ? Text(
                        value,
                        style: isArabicValue
                            ? arabicStyle(context, base: resolvedValueStyle)
                            : resolvedValueStyle,
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      )
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          value,
                          style: isArabicValue
                              ? arabicStyle(context, base: resolvedValueStyle)
                              : resolvedValueStyle,
                          textAlign: TextAlign.center,
                        ),
                      ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单词卡片顶部的阿语发音按钮：点击朗读 [word] 的 `arabic`。
///
/// 卡片正面与反面共用，保证阿语展示风格一致。
class WordCardArabicButton extends StatelessWidget {
  final WordItem word;
  final double width;
  final double height;

  const WordCardArabicButton({
    super.key,
    required this.word,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    // 用 SizedBox 收紧到卡片给定的槽位：M3 按钮默认最小高度（40 / 48）
    // 大于小卡片 0.3 倍高度时，否则会撑破卡片布局。
    return SizedBox(
      width: width,
      height: height,
      child: Button(
        size: Size(width, height),
        icon: const Icon(Icons.volume_up, size: 24.0),
        shape: RoundedRectangleBorder(borderRadius: BorderRadiusGeometry.vertical(top: Radius.circular(AppRadius.card))),
        onPressed: (){
          playTextToSpeech(word.arabic);
        },
        child: ButtonLabel(child: Text(word.arabic, style: arabicStyle(context, base: withoutColor(Theme.of(context).textTheme.displayLarge!)))),
      ),
    );
  }
}

/// 词性的中文展示（未知值原样显示）
String _wordPosLabel(String pos) {
  switch(pos) {
    case "Nominals": return "名词";
    case "Verbs": return "动词";
    case "Phrases and Clauses": return "短语与从句";
    case "Particles": return "虚词";
    case "Adverbial Expressions": return "状语表达";
    default: return pos;
  }
}

/// 展开层：单个有限动画同时驱动“移动 + 放大 + 翻转 + 遮罩加深”。
class _FlipWordCardOverlay extends StatefulWidget {
  final WordItem word;
  final Rect sourceRect;
  final bool reduceMotion;
  final bool masked;
  final List<WordMembership> memberships;
  final VoidCallback? onFavoriteChanged;

  /// 展开层里编辑完成后回传新词条，让原位卡片同步。
  final ValueChanged<WordItem>? onWordChanged;
  final VoidCallback onCloseCompleted;

  const _FlipWordCardOverlay({
    required this.word,
    required this.sourceRect,
    required this.reduceMotion,
    required this.masked,
    required this.memberships,
    required this.onCloseCompleted,
    this.onFavoriteChanged,
    this.onWordChanged,
  });

  @override
  State<_FlipWordCardOverlay> createState() => _FlipWordCardOverlayState();
}

class _FlipWordCardOverlayState extends State<_FlipWordCardOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// 展开层自己的词条副本：编辑后立刻刷新详情，不必等关闭再打开。
  late WordItem _word = widget.word;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: AppMotion.mediumLong);
    if (widget.reduceMotion) {
      // 减弱动态效果：直接呈现终态。
      _controller.value = 1.0;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 反向播放（或直接 pop），随后通知父级恢复原位卡片。
  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    if (!widget.reduceMotion) {
      await _controller.reverse();
    }
    if (!mounted) return;
    widget.onCloseCompleted();
    Navigator.of(context).pop();
  }

  void _onCardTap() {
    if (_closing) return;
    // 展开动画进行中忽略点击，避免动画未完成就反向播放。
    if (!widget.reduceMotion && _controller.isAnimating) return;
    _close();
  }

  /// 在展开层里直接编辑：保存后刷新本层与原位卡片。
  Future<void> _openEdit() async {
    if (_closing) return;
    final WordItem? updated = await pushPage<WordItem>(context, WordEditPage(word: _word));
    if (updated == null || !mounted) return;
    setState(() => _word = updated);
    widget.onWordChanged?.call(updated);
    widget.onFavoriteChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _close();
      },
      child: AnimatedBuilder(
        animation: _controller,
        builder: (BuildContext context, Widget? child) {
          final double raw = _controller.value;
          final Size screen = MediaQuery.sizeOf(context);
          final Rect targetRect = _targetRect(screen);
          // 移动 / 放大：强调曲线；翻转：标准曲线且略晚于移动开始。
          final double moveT = widget.reduceMotion ? 1.0 : AppMotion.emphasizedCurve.transform(raw);
          final double flipT = widget.reduceMotion
              ? 1.0
              : AppMotion.standardCurve.transform((((raw - 0.12) / 0.88).clamp(0.0, 1.0)));
          final double angle = math.pi * flipT;
          final bool showBack = angle >= math.pi / 2;
          final Rect currentRect = Rect.lerp(widget.sourceRect, targetRect, moveT)!;
          return Stack(
            children: [
              // 遮罩随动画逐渐加深；即使全透明也占满全屏以捕获点击。
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                  child: ColoredBox(color: Colors.black.withValues(alpha: 0.6 * raw)),
                ),
              ),
              Positioned.fromRect(
                rect: currentRect,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _onCardTap,
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0015)
                      ..rotateY(angle),
                    child: showBack
                      // 背面再绕 Y 轴旋转 π，抵消外层旋转造成的镜像。
                      ? Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()..rotateY(math.pi),
                          child: _FlipCardSurface(
                            word: _word,
                            width: currentRect.width,
                            height: currentRect.height,
                            showBack: true,
                            memberships: widget.memberships,
                            hintText: _collapseHint,
                            onFavoriteChanged: widget.onFavoriteChanged,
                            // 遮挡卡（学习 / 自评）不提供编辑入口。
                            onEdit: widget.masked ? null : _openEdit,
                          ),
                        )
                      : _FlipCardSurface(
                          word: _word,
                          width: currentRect.width,
                          height: currentRect.height,
                          showBack: false,
                          memberships: widget.memberships,
                          masked: widget.masked,
                          hintText: widget.masked ? _maskedHint : _expandHint,
                          onFavoriteChanged: widget.onFavoriteChanged,
                        ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 目标矩形：屏幕居中，宽高分别适配可用空间并保留边距。
  Rect _targetRect(Size screen) {
    final double targetWidth = math.min(screen.width * 0.92, screen.width - AppSpacing.sm);
    final double targetHeight = math.min(screen.height * 0.9, screen.height - AppSpacing.lg);
    final Offset center = Offset(screen.width / 2, screen.height / 2);
    return Rect.fromCenter(center: center, width: targetWidth, height: targetHeight);
  }
}
