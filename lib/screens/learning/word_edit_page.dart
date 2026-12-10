// 手动编辑单个词条：id 只读，其余属性可改。
// 词条 id 是词库数组下标，所以这里绝不新建 id、绝不改顺序，保存走
// AppData.updateWord，FSRS / 收藏 / 计划等以 id 为键的数据全部保持不变。

import 'package:arabic_learning/models/dict.dart';
import 'package:arabic_learning/services/app_data.dart';
import 'package:arabic_learning/services/global_state.dart';
import 'package:arabic_learning/theme/tokens.dart' show AppBreakpoints, AppSpacing;
import 'package:arabic_learning/widgets/kit.dart' show Button;
import 'package:arabic_learning/widgets/overlays.dart' show showSnackBar;
import 'package:arabic_learning/widgets/shared.dart' show appInputDecoration;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// 已知词性键与中文名，顺序即下拉框顺序。
const Map<String, String> _posOptions = {
  WordItem.posNominals: "名词",
  "Verbs": "动词",
  "Phrases and Clauses": "短语与从句",
  "Particles": "虚词",
  "Adverbial Expressions": "状语表达",
};

class WordEditPage extends StatefulWidget {
  final WordItem word;

  const WordEditPage({super.key, required this.word});

  @override
  State<WordEditPage> createState() => _WordEditPageState();
}

class _WordEditPageState extends State<WordEditPage> {
  late final TextEditingController _arabic = TextEditingController(text: widget.word.arabic);
  late final TextEditingController _chinese = TextEditingController(text: widget.word.chinese);
  late final TextEditingController _explanation = TextEditingController(text: widget.word.explanation);
  late final TextEditingController _root = TextEditingController(text: widget.word.root);
  late final TextEditingController _plural = TextEditingController(text: widget.word.plural);
  late final TextEditingController _present = TextEditingController(text: widget.word.present);
  late final TextEditingController _masdar = TextEditingController(text: widget.word.masdar);
  late final TextEditingController _categoryInput = TextEditingController();
  late final List<String> _categories = List<String>.of(widget.word.categories);
  late String _pos = widget.word.pos;
  late bool? _gender = widget.word.gender;

  @override
  void dispose() {
    for (final TextEditingController c in [
      _arabic,
      _chinese,
      _explanation,
      _root,
      _plural,
      _present,
      _masdar,
      _categoryInput,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// 添加一个分类标签；已存在或空白则忽略。
  void _addCategory([String? raw]) {
    final String value = (raw ?? _categoryInput.text).trim();
    _categoryInput.clear();
    if (value.isEmpty || _categories.contains(value)) return;
    setState(() => _categories.add(value));
  }

  Future<void> _save() async {
    final String arabic = _arabic.text.trim();
    final String chinese = _chinese.text.trim();
    if (arabic.isEmpty || chinese.isEmpty) {
      showSnackBar(context, "单词与中文释义不能为空");
      return;
    }
    final WordItem updated = WordItem(
      arabic: arabic,
      chinese: chinese,
      explanation: _explanation.text.trim(),
      className: widget.word.className,
      id: widget.word.id,
      root: _root.text.trim(),
      categories: _categories,
      pos: _pos,
      plural: _plural.text.trim(),
      gender: _gender,
      present: _present.text.trim(),
      masdar: _masdar.text.trim(),
    );
    if (!AppData().updateWord(updated)) {
      showSnackBar(context, "保存失败：词条已不存在");
      return;
    }
    context.read<Global>().uiLogger.info("手动修改词条 ${updated.id}: ${updated.arabic}");
    if (!mounted) return;
    Navigator.pop(context, updated);
  }

  Widget _field(String label, Widget child, {String? note}) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xxs),
          child,
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xxs),
              child: Text(
                note,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // 词性为空表示未标注；词库里出现未知值时也要能原样保留，动态补进选项。
    final List<String> posKeys = <String>["", ..._posOptions.keys];
    if (!posKeys.contains(_pos)) posKeys.add(_pos);
    final bool genderEnabled = _pos.isEmpty || _pos == WordItem.posNominals;
    return Scaffold(
      appBar: AppBar(title: const Text("编辑单词")),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Center(
            child: SizedBox(
              width: AppBreakpoints.contentWidth(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _field(
                    "ID",
                    Text("${widget.word.id}", style: theme.textTheme.bodyLarge),
                    note: "词条位置下标，固定不变",
                  ),
                  _field(
                    "归属课程",
                    Text(widget.word.className, style: theme.textTheme.bodyLarge),
                    note: "由词库导入结构决定，请通过词库管理调整",
                  ),
                  _field(
                    "单词",
                    TextField(
                      controller: _arabic,
                      textDirection: TextDirection.rtl,
                      decoration: appInputDecoration(context, hintText: "阿拉伯语词形"),
                    ),
                  ),
                  _field(
                    "中文释义",
                    TextField(
                      controller: _chinese,
                      decoration: appInputDecoration(context, hintText: "简短释义"),
                    ),
                  ),
                  _field(
                    "详细解释",
                    TextField(
                      controller: _explanation,
                      maxLines: 3,
                      minLines: 1,
                      decoration: appInputDecoration(context, hintText: "可选"),
                    ),
                  ),
                  _field(
                    "词性",
                    DropdownButtonFormField<String>(
                      initialValue: _pos,
                      isExpanded: true,
                      decoration: appInputDecoration(context),
                      items: [
                        for (final String key in posKeys)
                          DropdownMenuItem(
                            value: key,
                            child: Text(key.isEmpty ? "未标注" : "${_posOptions[key] ?? key}（$key）"),
                          ),
                      ],
                      onChanged: (String? value) => setState(() => _pos = value ?? ""),
                    ),
                  ),
                  _field(
                    "阴阳性",
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: -1, label: Text("未设置")),
                        ButtonSegment(value: 1, label: Text("阳性")),
                        ButtonSegment(value: 0, label: Text("阴性")),
                      ],
                      selected: {_gender == null ? -1 : (_gender! ? 1 : 0)},
                      showSelectedIcon: false,
                      onSelectionChanged: genderEnabled
                          ? (Set<int> value) => setState(
                              () => _gender = value.first < 0 ? null : value.first == 1,
                            )
                          : null,
                    ),
                    note: genderEnabled ? null : "仅名词有阴阳性，切换词性后可编辑",
                  ),
                  _field(
                    "词根",
                    TextField(
                      controller: _root,
                      textDirection: TextDirection.rtl,
                      decoration: appInputDecoration(context, hintText: "留空表示无词根"),
                    ),
                  ),
                  _field(
                    "复数",
                    TextField(
                      controller: _plural,
                      textDirection: TextDirection.rtl,
                      decoration: appInputDecoration(context, hintText: "可选"),
                    ),
                  ),
                  _field(
                    "现在式",
                    TextField(
                      controller: _present,
                      textDirection: TextDirection.rtl,
                      decoration: appInputDecoration(context, hintText: "动词现在式，可选"),
                    ),
                  ),
                  _field(
                    "动名词",
                    TextField(
                      controller: _masdar,
                      textDirection: TextDirection.rtl,
                      decoration: appInputDecoration(context, hintText: "可选"),
                    ),
                  ),
                  _field(
                    "分类",
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _categoryInput,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _addCategory(),
                          decoration: appInputDecoration(
                            context,
                            hintText: "输入标签后回车添加",
                            suffix: IconButton(
                              tooltip: "添加标签",
                              icon: const Icon(Icons.add),
                              onPressed: _addCategory,
                            ),
                          ),
                        ),
                        if (_categories.isNotEmpty) ...[
                          const SizedBox(height: AppSpacing.xs),
                          Wrap(
                            spacing: AppSpacing.xxs,
                            runSpacing: AppSpacing.xxs,
                            children: [
                              for (final String category in _categories)
                                InputChip(
                                  label: Text(category),
                                  labelStyle: theme.textTheme.labelMedium?.copyWith(
                                    color: theme.colorScheme.onSecondaryContainer,
                                  ),
                                  backgroundColor: theme.colorScheme.secondaryContainer,
                                  side: BorderSide.none,
                                  deleteIcon: Icon(
                                    Icons.close_rounded,
                                    size: 16.0,
                                    color: theme.colorScheme.onSecondaryContainer,
                                  ),
                                  onDeleted: () => setState(() => _categories.remove(category)),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                    note: "标签用于分类筛选与计划范围，删除后不再匹配",
                  ),
                  Button(
                    onPressed: _save,
                    child: const Text("保存"),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
