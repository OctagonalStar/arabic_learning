// 词根总览页：按词根浏览词库，展示释义、同根词数与已掌握数量。
//
// 数据源为 [RootIndex]（BKSearch.rebuild 时随词库一起重建）；收藏筛选读
// [RootFavoriteStore]，已掌握数量按 FSRS 的根卡/同根词卡判定。

import 'dart:math';

import 'package:arabic_learning/core/navigation.dart' show pushPage;
import 'package:arabic_learning/models/root.dart' show RootEntry;
import 'package:arabic_learning/services/favorites.dart' show RootFavoriteStore;
import 'package:arabic_learning/services/fsrs.dart' show FSRS;
import 'package:arabic_learning/services/search.dart' show RootIndex;
import 'package:arabic_learning/theme/tokens.dart' show AppSpacing;
import 'package:arabic_learning/theme/typography.dart' show arabicStyle;
import 'package:arabic_learning/widgets/flip_root_card.dart' show FlipRootCard;
import 'package:arabic_learning/widgets/shared.dart' show EmptyHintCard, appInputDecoration;
import 'package:material_ui/material_ui.dart';

class RootOverviewPage extends StatefulWidget {
  /// 仅展示已收藏词根（收藏页入口）。
  final bool onlyFavorites;

  const RootOverviewPage({super.key, this.onlyFavorites = false});

  @override
  State<RootOverviewPage> createState() => _RootOverviewPageState();
}

class _RootOverviewPageState extends State<RootOverviewPage> {
  final TextEditingController _controller = TextEditingController();
  late bool _onlyStarred = widget.onlyFavorites;
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<RootEntry> _filtered() {
    final Set<String> starred = RootFavoriteStore().keys.toSet();
    final String query = _query.trim();
    // 词根键永远是连写形式，无间隔展示时也要能用 «كتب» 搜到。
    final String queryKey = query.replaceAll(' ', '');
    return RootIndex.instance.entries.where((RootEntry root) {
      if (_onlyStarred && !starred.contains(root.key)) return false;
      if (query.isEmpty) return true;
      if (root.display.contains(query) ||
          root.key.contains(queryKey) ||
          root.meaning.contains(query)) {
        return true;
      }
      for (final String arabic in root.words.map((word) => word.arabic)) {
        if (arabic.contains(query)) return true;
      }
      return root.words.any((word) => word.chinese.contains(query));
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<RootEntry> roots = _filtered();
    return Scaffold(
      appBar: AppBar(title: const Text("词根总览")),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.xs, AppSpacing.sm, 0),
              child: TextField(
                controller: _controller,
                decoration: appInputDecoration(
                  context,
                  hintText: "搜索词根 / 释义 / 单词",
                  icon: const Icon(Icons.search),
                ),
                onChanged: (String value) {
                  setState(() {
                    _query = value;
                  });
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
              child: Row(
                children: [
                  FilterChip(
                    label: const Text("仅收藏"),
                    selected: _onlyStarred,
                    onSelected: (bool value) {
                      setState(() {
                        _onlyStarred = value;
                      });
                    },
                  ),
                  const Spacer(),
                  Text(
                    "${roots.length} 个词根",
                    style: textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Expanded(
              child: roots.isEmpty
                  ? Center(
                      child: EmptyHintCard(
                        _onlyStarred ? "暂无收藏词根" : "当前词库没有词根数据",
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      itemCount: roots.length,
                      separatorBuilder: (BuildContext context, int index) => const Divider(height: 1),
                      itemBuilder: (BuildContext context, int index) => _RootListTile(
                        root: roots[index],
                        onFavoriteChanged: () => setState(() {}),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 词根列表项：词根字母为主标题，释义 / 同根词数 / 已掌握数为副标题。
class _RootListTile extends StatelessWidget {
  final RootEntry root;
  final VoidCallback onFavoriteChanged;

  const _RootListTile({required this.root, required this.onFavoriteChanged});

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool starred = RootFavoriteStore().contains(root.key);
    int mastered = 0;
    for (final int wordId in root.wordIds) {
      if (FSRS().isContained(wordId)) mastered++;
    }
    return ListTile(
      title: Text(root.display, style: arabicStyle(context, base: textTheme.titleLarge)),
      subtitle: Text(
        "${root.meaning} · ${root.words.length} 个单词 · 已掌握 $mastered",
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        tooltip: starred ? "取消收藏词根" : "收藏词根",
        icon: Icon(
          starred ? Icons.star : Icons.star_border,
          color: starred ? scheme.primary : null,
        ),
        onPressed: () {
          RootFavoriteStore().toggle(root.key);
          onFavoriteChanged();
        },
      ),
      onTap: () => pushPage(context, RootDetailPage(root: root)),
    );
  }
}

/// 词根详情：整张词根卡片（反面同根词列表可点开单词卡片）。
class RootDetailPage extends StatefulWidget {
  final RootEntry root;

  const RootDetailPage({super.key, required this.root});

  @override
  State<RootDetailPage> createState() => _RootDetailPageState();
}

class _RootDetailPageState extends State<RootDetailPage> {
  @override
  Widget build(BuildContext context) {
    final MediaQueryData mediaQuery = MediaQuery.of(context);
    final double width = min(mediaQuery.size.width * 0.9, 460.0);
    final double height = min(mediaQuery.size.height * 0.72, 560.0);
    return Scaffold(
      appBar: AppBar(title: Text(widget.root.meaning, overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        child: Center(
          child: FlipRootCard(
            root: widget.root,
            width: width,
            height: height,
            onFavoriteChanged: () => setState(() {}),
          ),
        ),
      ),
    );
  }
}