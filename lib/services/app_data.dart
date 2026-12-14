// 全局应用数据单例（原 lib/vars/global.dart 拆分）。
// 承载 AppData（存储访问 / 词库导入 / TTS 模型加载）与词库导入结果 DictImportResult。

import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:flutter/foundation.dart';
import 'package:fsrs/fsrs.dart' show Card, ReviewLog;
import 'package:path_provider/path_provider.dart' as path_provider;

import 'package:arabic_learning/core/extensions.dart';
import 'package:arabic_learning/core/json_offload.dart';
import 'package:arabic_learning/core/statics.dart';
import 'package:arabic_learning/models/config.dart' show Config, LearningConfig;
import 'package:arabic_learning/models/dict.dart' show ClassItem, DictData, SourceItem, WordItem;
import 'package:arabic_learning/models/reading.dart' show ReadingData;
import 'package:arabic_learning/models/recitation_text.dart' show RecitationTextData;
import 'package:arabic_learning/models/synonym.dart' show SynonymData;
import 'package:arabic_learning/services/favorites.dart';
import 'package:arabic_learning/services/fsrs.dart';
import 'package:arabic_learning/services/memberships.dart';
import 'package:arabic_learning/services/model_manager.dart';
import 'package:arabic_learning/services/plan_store.dart';
import 'package:arabic_learning/services/push_session.dart';
import 'package:arabic_learning/models/root.dart' show compactRootDisplay;
import 'package:arabic_learning/services/search.dart';
import 'package:arabic_learning/services/speech_worker.dart';
import 'package:arabic_learning/services/synonyms.dart';
import 'package:arabic_learning/services/web_model_store.dart';
import 'package:arabic_learning/package_replacement/storage.dart';
import 'package:arabic_learning/package_replacement/fake_dart_io.dart' if (dart.library.io) 'dart:io' as io;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

/// 词库导入结果摘要
class DictImportResult {
  /// 成功导入的有效词条数（不含因阿语/中文为空而跳过的词条）
  final int importedCount;

  /// 因阿语或中文为空而跳过的词条数
  final int skippedCount;

  /// 导入的课程（class）数量
  final int classCount;

  /// 实际使用的词库名称（优先元数据 name，回退文件名）
  final String sourceName;

  /// 是否为 JSONL 格式
  final bool isJsonl;

  const DictImportResult({
    required this.importedCount,
    required this.skippedCount,
    required this.classCount,
    required this.sourceName,
    required this.isJsonl,
  });

  String get message =>
      "导入词条: $importedCount\n跳过无效词条: $skippedCount\n课程数: $classCount\n词库名称: $sourceName";
}

class AppData {
  static final AppData _instance = AppData._internal();
  factory AppData() => _instance;
  AppData._internal();

  bool inited = false;
  Logger logger = Logger("AppData");

  List<String> internalLogCapture = [];
  Config config = Config();

  /// 存储实例。非 final：每次 [init] 都重新获取（测试可借 [debugResetForInit]
  /// 在同一个进程里换一份 mock 存储重复初始化）。
  late SharedPreferences storage;
  late final io.Directory basePath;

  /// [basePath] 是否已赋值（`late final` 只能赋值一次，重复 [init] 需跳过）。
  bool _basePathReady = false;
  late DictData wordData;
  late ReadingData readingData;

  /// 课文（背诵）题库，与 `readingData` 同一套存储方式。
  RecitationTextData recitationTextData = RecitationTextData();
  sherpa_onnx.OfflineTts? vitsTTS;

  /// [vitsTTS] 当前装载的模型 id，用于切换模型时判断是否需要重载。
  String? _loadedTtsModelId;

  /// 本地 TTS 是否已就绪。原生端的模型在后台 isolate 里，主 isolate 没有
  /// [vitsTTS] 实例，调用方必须用这个 getter 判断（Web 仍可判 vitsTTS）。
  /// 后台 worker 崩溃后返回 false，下次播放会重新加载（并重新拉起 worker）。
  bool get ttsLoaded =>
      _loadedTtsModelId != null && (kIsWeb || SpeechWorker.alive);

  /// 启动阶段那次「后台 isolate 编码后回写词库」的进行中任务。
  Future<void>? _wordWriteInFlight;

  /// 词库写盘代际号：每次「写盘意图」递增。
  ///
  /// 启动阶段的回写是异步的（后台 isolate 编码 2~6MB JSON）。编码期间若用户
  /// 已经导入 / 删除 / 重置词库，代际号会变，这次快照必须丢弃，否则会用旧数据
  /// 覆盖新数据。
  int _wordWriteGeneration = 0;

  /// 实际完成的 `wordData` 写盘次数（诊断 / 测试用）。
  ///
  /// 用于断言「启动路径上没有变化就不写盘」与「回写只发生一次」。
  @visibleForTesting
  int debugWordWriteCount = 0;

  /// 等待最近一次异步词库回写落盘（测试 / 诊断用）。
  Future<void> get pendingWordWrite => _wordWriteInFlight ?? Future<void>.value();

  /// 仅测试用：清掉初始化标记，使下一次 [init] 重新读取当前存储内容。
  ///
  /// `AppData` 是单例且 [storage] 只会获取一次，测试需要在同一个进程里
  /// 用不同的 mock 存储验证多次 [init]，故提供这个重置入口（生产代码不调用）。
  @visibleForTesting
  void debugResetForInit() {
    inited = false;
    _wordWriteInFlight = null;
    wordData = const DictData(words: <WordItem>[], classes: <SourceItem>[]);
  }

  /// 「重置词库但保留复习进度」流程中暂存的卡片（仅内存，进程内有效）。
  List<({int oldId, String identity, Card card, ReviewLog log})>? _pendingFsrsRestore;

  /// 词库重置时暂存的词根卡。
  ///
  /// 根卡身份由词根内容（而非词下标）决定，重新导入后只要词库里还有同一
  /// 词根就能直接放回，不需要按词形匹配。
  List<({Card card, ReviewLog log})>? _pendingRootCards;
  
  int get wordCount => wordData.words.length;
  bool get isFirstStart => storage.getString("settingData") == null;

  /// 配置里选中的 TTS 模型 id；空串回退到默认模型。
  ///
  /// 非空 id 不要求内置：导入的模型同样按 id 当目录名使用。
  String get preferredTtsModelId {
    final String id = config.audio.preferredModelId;
    return id.isEmpty ? StaticsVar.defaultTtsModelId : id;
  }

  /// 配置里选中的 ASR 模型 id；空串回退到默认模型。
  ///
  /// 旧配置里已下架/已删除的 id 同样回退到默认模型，避免静默出空结果。
  String get preferredAsrModelId {
    final String id = config.audio.preferredAsrModelId;
    if (id.isEmpty) return StaticsVar.defaultAsrModelId;
    final bool builtIn =
        StaticsVar.asrModels.any((AsrModelInfo m) => m.id == id);
    if (!builtIn && !isAsrModelInstalled(id)) {
      return StaticsVar.defaultAsrModelId;
    }
    return id;
  }

  /// 首选 ASR 模型目录（内置与导入的 id 一律按目录名处理）。
  String get preferredAsrModelDir => StaticsVar.asrModelDir(preferredAsrModelId);

  /// 指定 TTS 模型是否已安装（按目录内容识别，内置与导入一视同仁）。
  bool isTtsModelInstalled(String id) {
    if (kIsWeb) return WebModelStore.typeOf(id) == 'tts';
    if (!_basePathReady) return false;
    return ModelManager.resolveTts(
          "${basePath.path}/${StaticsVar.ttsModelDir(id)}",
        ) !=
        null;
  }

  /// 指定 ASR 模型是否已安装（按目录内容识别，内置与导入一视同仁）。
  bool isAsrModelInstalled(String id) {
    if (kIsWeb) return WebModelStore.typeOf(id) == 'asr';
    if (!_basePathReady) return false;
    return ModelManager.resolveAsr(
          "${basePath.path}/${StaticsVar.asrModelDir(id)}",
        ) !=
        null;
  }

  bool get modelTTSDownloaded => isTtsModelInstalled(preferredTtsModelId);
  bool get asrModelDownloaded => isAsrModelInstalled(preferredAsrModelId);

  /// 已安装、且不属于内置目录的 TTS 模型 id。
  List<String> get importedTtsIds => _importedIds(
        StaticsVar.ttsModelRoot,
        StaticsVar.ttsModels.map((TtsModelInfo m) => m.id).toSet(),
        ModelManager.resolveTts,
        'tts',
      );

  /// 已安装、且不属于内置目录的 ASR 模型 id。
  List<String> get importedAsrIds => _importedIds(
        StaticsVar.asrModelRoot,
        StaticsVar.asrModels.map((AsrModelInfo m) => m.id).toSet(),
        ModelManager.resolveAsr,
        'asr',
      );

  List<String> _importedIds(
    String root,
    Set<String> builtIn,
    Object? Function(String dirPath) resolve,
    String type,
  ) {
    if (kIsWeb) {
      return WebModelStore.installedIds()
          .where((String id) =>
              !builtIn.contains(id) && WebModelStore.typeOf(id) == type)
          .toList();
    }
    if (!_basePathReady) return const <String>[];
    final String rootPath = "${basePath.path}/$root";
    if (!io.Directory(rootPath).existsSync()) return const <String>[];
    final List<String> ids = <String>[];
    for (final io.FileSystemEntity entity in io.Directory(rootPath).listSync()) {
      final String id = entity.path.replaceAll('\\', '/').split('/').last;
      if (builtIn.contains(id)) continue;
      if (resolve("$rootPath/$id") != null) ids.add(id);
    }
    ids.sort();
    return ids;
  }

  Future<void> init() async {
    if(inited) return;
    storage = await SharedPreferences.getInstance();
    // `basePath` 是 `late final`，只能赋值一次（测试会重复 init 同一个单例）；
    // Web 上从不读取它（path_provider 在浏览器无实现）。
    if(!kIsWeb && !_basePathReady) {
      basePath = (await path_provider.getApplicationDocumentsDirectory()) as io.Directory;
      _basePathReady = true;
    }

    // 模型元数据在浏览器 IndexedDB；读进内存后安装判断才能同步完成。
    if (kIsWeb) await WebModelStore.loadIndex();

    // 存储打开后立刻启动 FSRS 的「SQLite 打开 + 旧数据迁移」，但**不等待**：
    // 它只依赖 storage 已就绪（读旧 fsrsData / pushSessionData 做首启迁移），
    // 与后面的词库解析互不依赖，因此让两者重叠执行。
    final Future<void> fsrsOpening = FSRS().initAsync();

    // 词库 + 阅读数据解析（非首次启动才有数据）。原生端解码跑在后台 isolate。
    final Future<void>? dictFuture = isFirstStart ? null : _initDictAndReading();

    // 三个小键只依赖 storage，与词库解析并发：同义对 / 收藏 / 计划学习。
    //
    // 键缺失时用 `reload()`（= 只读，不写）而不是 `init()`（会立刻把默认值
    // `setString` 写回）：启动阶段不该因为「读到空」就整份重写偏好文件，
    // 默认值等到第一次真实改动时由各自的 `save()` 落地。
    if(storage.containsKey("synonymData")) {
      SynonymStore().init();
    } else {
      SynonymStore().reload();
      logger.fine("未发现同义对数据，留待首次标记时写入");
    }
    if(storage.containsKey(FavoriteStore.storageKey)) {
      FavoriteStore().init(); // 收藏数据（键为词条 id）
    } else {
      FavoriteStore().reload();
      logger.fine("未发现收藏数据，留待首次收藏时写入");
    }
    if(storage.containsKey(RootFavoriteStore.storageKey)) {
      RootFavoriteStore().init(); // 词根收藏（键为归一化词根）
    } else {
      RootFavoriteStore().reload();
      logger.fine("未发现词根收藏数据，留待首次收藏时写入");
    }
    final Future<void> planFuture = PlanStore().init(); // 计划学习（配置 + 当日快照）

    // 汇合三路并发任务。词库解析内部已保证「解码 → 构造 → 索引重建」的串行
    // 依赖（BKSearch 依赖 words，Membership 依赖 classes）。
    //
    // `Future.wait` 会给每个 Future 都挂上错误处理，因此任一路失败都不会留下
    // 未处理的异步错误；默认 eagerError=false，会等全部完成后再抛第一个错误
    // （与改造前「init 抛错」的对外行为一致）。
    await Future.wait(<Future<void>>[
      ?dictFuture,
      planFuture,
      fsrsOpening,
    ]);
    inited = true;
  }

  /// 读取、解析并落地 `wordData` / `readingData` / `recitationTextData`
  /// （非首次启动路径）。
  ///
  /// 顺序依赖：解码（可在后台 isolate）→ 构造 [DictData] / [ReadingData] /
  /// [RecitationTextData]（必须在主 isolate，自定义类不可跨 isolate）→ 索引重建。
  ///
  /// 失败语义与改造前逐条一致：
  /// - `wordData` 缺失/为空 → 记 severe 日志并降级为空词库（不抛）；
  /// - `wordData` 损坏 → 异常上抛（由 Global 的初始化错误处理接管，与改造前相同）；
  /// - `readingData` 缺失 → 用 `{"units": []}`；损坏 → 异常上抛（同改造前）。
  Future<void> _initDictAndReading() async {
    final String? wordRaw = storage.getString("wordData");
    final String readingRaw =
        storage.getString("readingData") ?? "{\"units\": []}";
    final String recitationTextRaw =
        storage.getString("recitationTextData") ?? "{\"units\": []}";

    // 两个解码并发（原生端各占一个后台 isolate；Web 端是同步解码，立即返回）。
    // 用 `Future.wait` 而不是「先 await A 再 await B」：后者在 A 较慢而 B 已
    // 失败时，B 的错误会短暂没有监听者（Dart 会报 unhandled error）。`wait`
    // 会立刻给两者挂上处理器，且按列表顺序抛第一个错误 —— 词库错误优先，
    // 与改造前「先解析 wordData」的失败顺序一致。
    final List<Object?> decoded = await Future.wait(<Future<Object?>>[
      (wordRaw == null || wordRaw.isEmpty)
          ? Future<Object?>.value(null)
          : decodeJsonOffMain(wordRaw),
      decodeJsonOffMain(readingRaw),
      decodeJsonOffMain(recitationTextRaw),
    ]);

    final Object? wordMap = decoded[0];
    if(wordMap == null) {
      // 存储缺失时不抛出：降级为空词库继续初始化，避免启动直接失败。
      logger.severe("未找到词库数据，按空词库继续初始化");
      wordData = DictData(words: [], classes: []);
    } else {
      wordData = DictData.buildFromMap(wordMap as Map<String, dynamic>);
    }
    readingData = ReadingData.buildFromMap(decoded[1] as Map<String, dynamic>);
    recitationTextData =
        RecitationTextData.buildFromMap(decoded[2] as Map<String, dynamic>);

    // 存量阴阳性纠正：只有真的改动了才回写；回写不阻塞首帧（见 _scheduleWordDataPersist）。
    if(normalizeWordGenders()) _scheduleWordDataPersist();

    // 注意：`BKSearch.init` 仍在主 isolate 构建索引，这是启动路径上**剩余的最大
    // 阻塞点**。实测（Linux x86_64 / Dart 3.13 / `flutter test`，含 BK-Tree 打乱
    // 插入与中文 1-gram/2-gram 倒排）：
    //   5000 词 ≈ 204ms，20000 词 ≈ 797ms。
    // 本轮按计划**不改**搜索索引：索引内部持有 `Set<WordItem>` 与闭包，
    // 无法直接跨 isolate 返回，要搬必须先改成可发送的纯数据结构，另行评估。
    // 词根索引的行为开关：必须在 BKSearch 之前设好，索引构建时即生效。
    _applyRootSettings();
    if(!BKSearch.isReady) BKSearch.init(wordData.words);
    // 词库可能已被替换而搜索索引跳过重建（`init` 在已初始化时直接返回），
    // 词根索引必须跟着词库走，这里无条件对齐一次。
    RootIndex.instance.rebuild(wordData.words);
    WordMembershipIndex.instance.rebuild(wordData.classes);
  }

  /// 把学习设置里的两个词根开关同步到索引/展示层的全局标志。
  void _applyRootSettings() {
    final LearningConfig learning = config.learning;
    rootDeriveFallback = learning.deriveRoots;
    compactRootDisplay = learning.compactRoots;
  }

  /// 学习设置变化后同步两个词根开关；开关真的变了才重建词根索引。
  ///
  /// 只重建词根索引，不碰搜索索引（重建 BK-Tree 要几秒，而开关不影响它）。
  void applyRootSettings() {
    final LearningConfig learning = config.learning;
    final bool changed = rootDeriveFallback != learning.deriveRoots ||
        compactRootDisplay != learning.compactRoots;
    _applyRootSettings();
    if (changed) RootIndex.instance.rebuild(wordData.words);
  }

  Future<void> initStorageValue() async {
      // 首次启动写默认值：作废任何进行中的异步词库回写（顺序不能反）。
      _wordWriteGeneration++;
      await storage.setString("wordData", jsonEncode({"Words": [], "Classes": {}}));
      await storage.setString("readingData", jsonEncode({"units": []}));
      await storage.setString("recitationTextData", jsonEncode({"units": []}));
      await storage.setString("synonymData", jsonEncode(const SynonymData().toMap()));
      await storage.setString("favoriteData", jsonEncode(FavoriteStore().toMap()));
      await storage.setString("planData", jsonEncode(PlanStore.defaultData()));
      wordData = DictData(words: [], classes: []);
      WordMembershipIndex.instance.rebuild(wordData.classes);
      logger.info("配置表初始化完成");
  }

  // load TTS model if any
  Future<void> loadTTS(double playRate) async {
    final String id = preferredTtsModelId;
    if (_loadedTtsModelId == id && (kIsWeb || SpeechWorker.alive)) return;
    if (!isTtsModelInstalled(id)) return;

    resetTTS();
    final TtsModelFiles? files;
    final String dir;
    if (kIsWeb) {
      final WebModelMeta? meta = WebModelStore.metaOf(id);
      if (meta == null) return;
      files = ModelManager.resolveTtsNames(
        meta.names,
        hasEspeakData: meta.hasEspeakData,
      );
      dir = 'models/$id';
    } else {
      dir = "${basePath.path}/${StaticsVar.ttsModelDir(id)}";
      files = ModelManager.resolveTts(dir);
    }
    if (files == null) return;
    // VITS 与 Kokoro 都由 espeak-ng 做文本转音素；Web 的 wasm 1.13.8 内置
    // espeak-ng，dataDir 必须指向 espeak-ng-data 目录（Kokoro 也要求非空）。
    final String dataDir =
        files.hasEspeakData ? '$dir/espeak-ng-data' : dir;
    logger.info(
        "TTS: 加载本地TTS中 ($id, ${files.kind.name}, dir=$dir, dataDir=$dataDir)");
    if (kIsWeb) {
      await sherpa_onnx.initBindingsAsync();
      await WebModelStore.mount(
        id,
        files: <String>[
          files.model,
          files.tokens,
          if (files.voices != null) files.voices!,
        ],
        espeakData: files.hasEspeakData,
      );
    }
    // 原生端不在主 isolate 初始化绑定：模型加载与推理都搬到了后台 isolate。

    final sherpa_onnx.OfflineTtsModelConfig modelConfig;
    switch (files.kind) {
      case TtsModelKind.vits:
        modelConfig = sherpa_onnx.OfflineTtsModelConfig(
          vits: sherpa_onnx.OfflineTtsVitsModelConfig(
            model: "$dir/${files.model}",
            tokens: '$dir/${files.tokens}',
            dataDir: dataDir,
            lengthScale: 1 / playRate,
          ),
          numThreads: kIsWeb ? 1 : 2,
          debug: false,
          provider: 'cpu',
        );
      case TtsModelKind.kokoro:
        modelConfig = sherpa_onnx.OfflineTtsModelConfig(
          kokoro: sherpa_onnx.OfflineTtsKokoroModelConfig(
            model: "$dir/${files.model}",
            voices: "$dir/${files.voices}",
            tokens: '$dir/${files.tokens}',
            dataDir: dataDir,
            lengthScale: 1 / playRate,
          ),
          numThreads: kIsWeb ? 1 : 2,
          debug: false,
          provider: 'cpu',
        );
    }
    final config = sherpa_onnx.OfflineTtsConfig(
      model: modelConfig,
      maxNumSenetences: 1,
    );

    try {
      if (kIsWeb) {
        vitsTTS = sherpa_onnx.OfflineTts(config);
      } else {
        // 原生端：模型常驻后台 isolate（推理同样在那边），主线程只记状态。
        // key 含语速：lengthScale 已烘进配置，语速变了要重新建实例。
        await SpeechWorker.loadTts(config, key: '$id|$playRate');
      }
    } catch (e, s) {
      logger.severe("TTS: 本地模型加载失败 ($id, dir=$dir)", e, s);
      rethrow;
    }
    _loadedTtsModelId = id;
    logger.info("TTS: 本地TTS加载完成 ($id)");
  }

  /// 释放已加载的本地 TTS（切换模型或删除模型前调用）。
  void resetTTS() {
    vitsTTS?.free(); // 原生端为 null（模型在后台 isolate）
    vitsTTS = null;
    _loadedTtsModelId = null;
    if (!kIsWeb) SpeechWorker.resetTts();
  }

  /// Non-Format Data:
  /// {
  ///    "ClassName": [
  ///       {
  ///        "chinese": {Chinese},
  ///        "arabic": {arabic},
  ///        "explanation": {explanation}
  ///       }, ...
  ///    ]
  /// }
  /// Format Data:
  /// {
  ///    "Words" : [
  ///      {
  ///        "arabic": {arabic},
  ///        "chinese": {Chinese},
  ///        "explanation": {explanation},
  ///        "subClass": {ClassName},
  ///        "learningProgress": {times} //int
  ///       }, ...
  ///   ],
  ///   "Classes": {
  ///        "SourceJsonFileName": {
  ///          "ClassName": [wordINDEX],
  ///        }
  ///    }
  /// }
  /// 将[data]（`{类名: [词条...]}`）格式化为[DictData]。
  ///
  /// 兼容旧版JSON词库与新JSONL词库（解析后结构一致）：
  /// - `explanation` 依次取 `explanation` / `example`；
  /// - `root`、`categories` 及 `properties` 中的词性/复数/阴阳性/现在时/动名词缺省时使用默认值；
  /// - 阿拉伯语或中文为空的词条会被跳过并计入[skipped]；
  /// - 命中的已有词条会用新词库的词形信息补充/覆盖（新库优先）：`root`/`pos`/`plural`/
  ///   `present`/`masdar` 非空即覆盖，`gender` 非 null 即覆盖，`categories` 取并集，
  ///   `explanation` 仅在旧值为空时填入；`arabic`/`chinese`/`className`/`id` 保留旧值。
  ///
  /// [displayName] 为词库展示名（旧版JSON为空）；
  /// 同名`sourceName`再次导入时会替换旧源数据而不是追加课程。
  ({DictData data, int imported, int skipped}) dataFormater(
    Map<String, dynamic> data,
    DictData existData,
    String sourceName, {
    String displayName = "",
  }) {
    logger.info("开始词汇格式化");
    
    // 精确阿语串 -> 词下标（同一串视为同词，保留原有复用行为）
    final Map<String, int> rawWordMap = {};
    // 保守身份键 -> 候选词下标列表；命中后仍需逐个做严格释义比对才合并
    final Map<String, List<int>> identityMap = {};
    final List<String> chineseList = [];
    for(int i = 0; i < existData.words.length; i++) {
      WordItem x = existData.words[i];
      rawWordMap[x.arabic] = i;
      (identityMap[x.arabic.identityKey()] ??= <int>[]).add(i);
      chineseList.add(x.chinese); // Keep list for indexing since it maps 1:1 with word id
    }
    
    int counter = existData.words.length;
    int imported = 0;
    int skipped = 0;

    // 查找已有数据中是否有同名的源数据组；
    // 同名导入时替换旧源（清空旧 subClasses，避免重复课程）。
    int exSourceIndex = existData.classes.indexWhere(
      (SourceItem x) => x.sourceJsonFileName == sourceName,
    );
    if(exSourceIndex == -1){
      existData.classes.add(SourceItem(
        sourceJsonFileName: sourceName,
        displayName: displayName,
        subClasses: [],
      ));
      exSourceIndex = existData.classes.length - 1;
    } else {
      SourceItem oldSource = existData.classes[exSourceIndex];
      existData.classes[exSourceIndex] = SourceItem(
        sourceJsonFileName: sourceName,
        displayName: displayName.isNotEmpty ? displayName : oldSource.displayName,
        subClasses: [],
      );
    }
    SourceItem exSource = existData.classes[exSourceIndex];

    for(var className in data.keys){
      ClassItem exClass = ClassItem(className: className, wordIndexs: []);
      for(var word in data[className]){
        String newRaw = _asString(word["arabic"]);
        String newChinese = _asString(word["chinese"]);
        // 阿语或中文为空的词条视为无效，跳过并计数
        if (newRaw.trim().isEmpty || newChinese.trim().isEmpty) {
          skipped++;
          continue;
        }
        imported++;

        final String newIdentity = newRaw.identityKey();
        int existingIndex = -1;

        if (rawWordMap.containsKey(newRaw)) {
          existingIndex = rawWordMap[newRaw]!;
        } else {
          // 身份键相同（仅发音符号/括号差异）时，还需释义严格相似才视为同一词。
          final List<int>? candidates = identityMap[newIdentity];
          if (candidates != null) {
            for (final int candidate in candidates) {
              if (chineseList[candidate].hasSimilarMeaning(newChinese)) {
                existingIndex = candidate;
                break;
              }
            }
          }
        }

        final Map<dynamic, dynamic> properties =
            word["properties"] is Map ? word["properties"] as Map : const {};
        final String pos = _asString(properties["pos"]);
        bool? gender;
        if (properties["gender"] is bool) gender = properties["gender"] as bool;

        final WordItem incoming = WordItem(
          arabic: newRaw,
          chinese: newChinese,
          explanation: _asString(word["explanation"] ?? word["example"]),
          className: className,
          id: existingIndex != -1 ? existingIndex : counter,
          root: _asString(word["root"]),
          categories: word["categories"] is List
              ? List<String>.from(word["categories"] as List)
              : const [],
          pos: pos,
          plural: _asString(properties["plural"]),
          // 仅名词有阴阳性；非名词在词库中的 gender 为占位值，导入时忽略。
          gender: WordItem.normalizeGender(pos, gender),
          present: _asString(properties["present"]),
          masdar: _asString(properties["masdar"]),
        );

        if (existingIndex != -1) {
          // 命中已有词条：归属到本课程，并补充/覆盖词形信息，不新增词条。
          if(!exClass.wordIndexs.contains(existingIndex)) {
            exClass.wordIndexs.add(existingIndex);
          }
          existData.words[existingIndex] =
              existData.words[existingIndex].supplement(incoming);
          continue;
        }

        exClass.wordIndexs.add(counter);
        existData.words.add(incoming);
        rawWordMap[newRaw] = counter;
        (identityMap[newIdentity] ??= <int>[]).add(counter);
        chineseList.add(newChinese);
        counter ++;
      }
      exSource.subClasses.add(exClass);
    }
    return (data: existData, imported: imported, skipped: skipped);
  }

  /// 数据纠正：仅名词（[WordItem.posNominals]）有阴阳性。过渡版本会为所有非
  /// 名词词条写入占位 gender（恒为 true），此处统一置空；名词及词性未知
  /// （pos 为空）的旧数据保持不变。
  ///
  /// 返回是否有词条被改动（调用方据此决定是否回写存储）。
  bool normalizeWordGenders() {
    bool changed = false;
    // 词表可能来自 const DictData（不可变列表），复制后再改写以保证通用性。
    final List<WordItem> words = List<WordItem>.of(wordData.words);
    for (int i = 0; i < words.length; i++) {
      final WordItem word = words[i];
      final bool? fixed = WordItem.normalizeGender(word.pos, word.gender);
      if (fixed != word.gender) {
        words[i] = word.withGender(fixed);
        changed = true;
      }
    }
    if (changed) {
      wordData = DictData(words: words, classes: wordData.classes);
      logger.info("已纠正非名词词条的阴阳性占位数据");
    }
    return changed;
  }

  /// 就地替换一条词条（按 [WordItem.id] 定位，不重排、不改变 id）。
  ///
  /// 词条 id 是位置下标，所以只改内容不改顺序，FSRS、收藏、计划等以 id 为键的
  /// 旁路数据全部保持有效。写入后重建检索与词根索引。id 越界返回 false。
  bool updateWord(WordItem word) {
    final List<WordItem> words = List<WordItem>.of(wordData.words);
    if (word.id < 0 || word.id >= words.length) return false;
    // 非名词不该带阴阳性，写入前统一纠正，避免与 normalizeWordGenders 打架。
    words[word.id] = word.withGender(WordItem.normalizeGender(word.pos, word.gender));
    wordData = DictData(words: words, classes: wordData.classes);
    _persistWordData();
    logger.info("已修改词条 ${word.id}: ${word.arabic}");
    return true;
  }

  /// 删除整个词库来源（**仅解除归属，保留词条本体**）。
  ///
  /// 适用于「删除一个导入的词库」。不删除、不重排 `words`，因此不影响以
  /// 位置为 id 的 FSRS 复习数据与每日推送断点。返回被删除来源的展示名；
  /// 来源不存在时返回 null。
  String? deleteDictSource(String sourceJsonFileName) {
    final int index = wordData.classes.indexWhere(
      (SourceItem source) => source.sourceJsonFileName == sourceJsonFileName,
    );
    if (index == -1) return null;
    final String displayName = wordData.classes[index].name;
    final List<SourceItem> classes = List<SourceItem>.of(wordData.classes)..removeAt(index);
    wordData = DictData(words: wordData.words, classes: classes);
    FavoriteStore().removeAll(unreferencedWordIds()); // 收藏按 id 同步：丢弃因删库失去归属的词条收藏
    _persistWordData();
    logger.info("已删除词库来源: $sourceJsonFileName（词条保留）");
    return displayName;
  }

  /// 未被任何课程 [ClassItem.wordIndexs] 引用的词条下标集合。
  Set<int> unreferencedWordIds() {
    final Set<int> referenced = <int>{};
    for (final SourceItem source in wordData.classes) {
      for (final ClassItem course in source.subClasses) {
        referenced.addAll(course.wordIndexs);
      }
    }
    final Set<int> orphans = <int>{};
    for (int i = 0; i < wordData.words.length; i++) {
      if (!referenced.contains(i)) orphans.add(i);
    }
    return orphans;
  }

  /// 彻底删除未被任何课程引用的词条（真正删词）。
  ///
  /// 通过 `old→new` 下标映射同步重写 `words`、所有 `ClassItem.wordIndexs`、
  /// FSRS 卡片与复习日志（丢弃被删词条的卡片），并清空每日推送断点、重建派生索引。
  /// **注意**：会重排词条位置，被删词条上的 FSRS 进度将永久丢失。
  /// 返回 `(removedWords, removedCards)`。
  ({int removedWords, int removedCards}) compactUnreferencedWords() {
    final Set<int> orphans = unreferencedWordIds();
    if (orphans.isEmpty) return (removedWords: 0, removedCards: 0);

    final List<WordItem> newWords = [];
    final Map<int, int> oldToNew = {};
    for (int i = 0; i < wordData.words.length; i++) {
      if (orphans.contains(i)) continue;
      oldToNew[i] = newWords.length;
      newWords.add(wordData.words[i]);
    }

    final List<SourceItem> newClasses = [];
    for (final SourceItem source in wordData.classes) {
      final List<ClassItem> subClasses = [];
      for (final ClassItem course in source.subClasses) {
        final List<int> mapped = [];
        for (final int old in course.wordIndexs) {
          final int? neu = oldToNew[old];
          if (neu != null) mapped.add(neu); // 丢弃越界的脏引用
        }
        subClasses.add(ClassItem(className: course.className, wordIndexs: mapped));
      }
      newClasses.add(SourceItem(
        sourceJsonFileName: source.sourceJsonFileName,
        displayName: source.displayName,
        subClasses: subClasses,
      ));
    }

    final int removedCards = FSRS().remapWordIds(oldToNew);
    FavoriteStore().remap(oldToNew); // 收藏按 id 同步：丢弃已删词条的收藏

    wordData = DictData(words: newWords, classes: newClasses);
    _persistWordData();
    PushSessionStore.clear();
    logger.info("清理未归属词条: ${orphans.length} 个，丢弃复习卡片 $removedCards 张");
    return (removedWords: orphans.length, removedCards: removedCards);
  }

  /// 重建全部派生索引（BKSearch / WordMembershipIndex）并回写经阴阳性纠正的数据。
  ///
  /// 只修复**派生**数据；无法恢复已丢失的课程归属（`ClassItem.wordIndexs`
  /// 是归属的唯一权威来源），也无法找回已被删除的词条。返回异常统计文本。
  String repairIndexes() {
    normalizeWordGenders();
    _persistWordData();
    final int orphans = unreferencedWordIds().length;
    final int outOfRangeCards = FSRS().outOfRangeCardCount(wordData.words.length);
    return "已重建词库索引。\n"
        "未归属词条: $orphans\n"
        "越界复习卡片: $outOfRangeCards";
  }

  /// 是否存在「重置词库但保留复习进度」流程中暂存的待恢复卡片。
  bool get hasPendingFsrsRestore => _pendingFsrsRestore != null;

  /// 重置全部词库（清空词库与课程归属），但把复习进度按**词形**暂存到内存，
  /// 供重新导入后调用 [restoreFsrsFromPending] 恢复。
  ///
  /// 清空同时会清空 FSRS 卡片（持久化），避免卡片继续按旧位置 id 指向已不存在的
  /// 词条。暂存的进度**仅存在于本次会话**，中途退出将无法恢复；阅读题与同义词
  /// 标记不受影响。返回暂存的卡片数。
  int resetDictsPreservingFsrs() {
    final FSRS fsrs = FSRS();
    final List<({int oldId, String identity, Card card, ReviewLog log})> pending = [];
    final List<({Card card, ReviewLog log})> pendingRoots = [];
    final int wordCount = wordData.words.length;
    for (final ({Card card, ReviewLog log}) entry in fsrs.alignedCards()) {
      final int oldId = entry.card.cardId;
      // 词根卡不依赖词下标，直接暂存（重新导入后按词根键恢复）。
      if (RootIndex.instance.ofCardId(oldId) != null) {
        pendingRoots.add(entry);
        continue;
      }
      if (oldId < 0 || oldId >= wordCount) continue; // 越界脏卡直接丢弃
      final String identity = wordData.words[oldId].arabic.identityKey();
      if (identity.isEmpty) continue;
      pending.add((oldId: oldId, identity: identity, card: entry.card, log: entry.log));
    }
    _pendingFsrsRestore = pending;
    _pendingRootCards = pendingRoots;
    fsrs.clearCards();
    FavoriteStore().clear(); // 收藏不按词形恢复：清空词库时一并丢弃
    // 必须用可增长的列表：重新导入时 dataFormater 会向 classes/words 追加。
    wordData = DictData(words: <WordItem>[], classes: <SourceItem>[]);
    _persistWordData();
    logger.info("已重置词库，内存暂存 ${pending.length} 张复习卡片待恢复");
    return pending.length;
  }

  /// 重新导入完成后，按词形把暂存的复习进度映射到新词条。
  /// 未能匹配到新词条的卡片会被丢弃。返回 `(restored, dropped)`。
  ({int restored, int dropped}) restoreFsrsFromPending() {
    final List<({int oldId, String identity, Card card, ReviewLog log})>? pending =
        _pendingFsrsRestore;
    if (pending == null) return (restored: 0, dropped: 0);

    final Map<String, List<int>> byIdentity = <String, List<int>>{};
    for (int i = 0; i < wordData.words.length; i++) {
      (byIdentity[wordData.words[i].arabic.identityKey()] ??= <int>[]).add(i);
    }

    final List<({Card card, ReviewLog log})> restored = [];
    int dropped = 0;
    for (final ({int oldId, String identity, Card card, ReviewLog log}) entry in pending) {
      final List<int>? candidates = byIdentity[entry.identity];
      if (candidates == null || candidates.isEmpty) {
        dropped++;
        continue;
      }
      final int newId = candidates.removeAt(0);
      restored.add((
        card: entry.card.copyWith(cardId: newId),
        log: ReviewLog(
          cardId: newId,
          rating: entry.log.rating,
          reviewDateTime: entry.log.reviewDateTime,
          reviewDuration: entry.log.reviewDuration,
        ),
      ));
    }
    // 词根卡：新词库里还能找到同一词根才恢复，否则丢弃。
    final List<({Card card, ReviewLog log})> roots =
        (_pendingRootCards ?? const <({Card card, ReviewLog log})>[])
            .where((({Card card, ReviewLog log}) entry) =>
                RootIndex.instance.ofCardId(entry.card.cardId) != null)
            .toList();
    FSRS().setAlignedCards(<({Card card, ReviewLog log})>[...restored, ...roots]);
    _pendingFsrsRestore = null;
    _pendingRootCards = null;
    logger.info("恢复复习进度: ${restored.length} 张，丢弃 $dropped 张；词根卡 ${roots.length} 张");
    return (restored: restored.length, dropped: dropped);
  }

  /// 放弃暂存的复习进度（清空待恢复快照）。
  void discardPendingFsrsRestore() {
    _pendingFsrsRestore = null;
    _pendingRootCards = null;
    logger.info("已放弃待恢复的复习进度");
  }

  /// 持久化当前 `wordData` 并重建检索 / 归属索引。
  void _persistWordData() {
    _wordWriteGeneration++; // 作废进行中的异步回写（它的快照已过期）
    storage.setString("wordData", jsonEncode(wordData.toMap()));
    debugWordWriteCount++;
    BKSearch.rebuild(wordData.words);
    WordMembershipIndex.instance.rebuild(wordData.classes);
  }

  /// 启动 / 备份恢复路径上的「存量数据纠正」回写：在后台 isolate 编码，不阻塞首帧。
  ///
  /// 与 [_persistWordData] 的差别只在编码位置：`toMap()` 必须在主 isolate
  /// 做（自定义类），但 2~6MB 的 `jsonEncode` 可以搬走。编码期间若词库被
  /// 改动（导入 / 删除 / 重置都会递增 [_wordWriteGeneration]），本次快照
  /// 直接丢弃，绝不覆盖新数据。
  ///
  /// 调用方：启动解析（[init]）与备份恢复（`Global.reloadStoredData`）。
  void persistWordDataDeferred() => _scheduleWordDataPersist();

  void _scheduleWordDataPersist() {
    final int generation = ++_wordWriteGeneration;
    final Map<String, dynamic> snapshot = wordData.toMap();
    _wordWriteInFlight = () async {
      try {
        final String encoded = await encodeJsonOffMain(snapshot);
        if (generation != _wordWriteGeneration) {
          logger.fine("词库已变更，丢弃过期的启动回写");
          return;
        }
        await storage.setString("wordData", encoded);
        debugWordWriteCount++;
        logger.info("已回写纠正后的词库数据");
      } catch (e) {
        // 回写失败不影响启动：内存中的数据仍然可用，下次改动会再写。
        logger.severe("词库回写失败: $e");
      }
    }();
  }

  static String _asString(dynamic value) => value == null ? "" : value.toString();

  /// 导入词库原始文本，自动识别旧版JSON对象与新JSONL格式。
  ///
  /// [rawText] 支持：
  /// - 旧版JSON对象文本：`{"课程名": [{"arabic":..,"chinese":..,"explanation":..}]}`
  /// - 新JSONL文本：首行元数据 `{"metadata": true, "name": "..."}`（同时兼容拼写
  ///   `matedata`），其后每行 `{"class": "1", "words": [{"arabic":..,"chinese":..,
  ///   "example":..,"root":..,"categories":[..],"properties":{...}}]}`
  ///
  /// [source] 为词库文件名，作为`sourceJsonFileName`用于去重/替换。
  DictImportResult importDictData(String rawText, String source) {
    logger.info("收到词汇导入请求");
    final String text = rawText.trim();
    bool isJsonl = false;
    String displayName = "";
    Map<String, dynamic> parsed;

    // 优先尝试整体JSON解码：旧版JSON（含多行美化）可成功；
    // JSONL 因多个独立对象相邻而解码失败，从而回退到逐行解析。
    Map<String, dynamic>? wholeObject;
    try {
      final dynamic decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) wholeObject = decoded;
    } catch (_) {
      wholeObject = null;
    }

    if (wholeObject != null &&
        !wholeObject.containsKey("metadata") &&
        !wholeObject.containsKey("matedata") &&
        !wholeObject.containsKey("words")) {
      // 旧版JSON对象
      parsed = wholeObject;
    } else {
      // 新JSONL：逐行解析，忽略空行与无法解析的行
      isJsonl = true;
      parsed = {};
      for (final String rawLine in text.split("\n")) {
        final String line = rawLine.trim();
        if (line.isEmpty) continue;
        dynamic decoded;
        try {
          decoded = jsonDecode(line);
        } catch (_) {
          continue;
        }
        if (decoded is! Map) continue;
        final Map<String, dynamic> obj = Map<String, dynamic>.from(decoded);

        // 元数据行（兼容旧拼写 matedata）
        if (obj.containsKey("metadata") || obj.containsKey("matedata")) {
          final dynamic name = obj["name"];
          if (name is String && name.trim().isNotEmpty) displayName = name.trim();
          continue;
        }

        // 课程单元行
        if (obj.containsKey("words")) {
          final dynamic words = obj["words"];
          if (words is List) {
            parsed[_normalizeClassName(obj["class"])] = words;
          }
        }
      }
    }

    final ({DictData data, int imported, int skipped}) fmt =
        dataFormater(parsed, wordData, source, displayName: displayName);
    wordData = fmt.data;
    normalizeWordGenders();
    // 走统一的落盘入口：除了写盘 + 重建索引，还会递增写盘代际号，
    // 使启动阶段可能在途的「纠正后回写」快照作废（否则它会覆盖本次导入）。
    _persistWordData();
    logger.info("词汇导入完成");

    return DictImportResult(
      importedCount: fmt.imported,
      skippedCount: fmt.skipped,
      classCount: parsed.length,
      sourceName: displayName.isNotEmpty ? displayName : source,
      isJsonl: isJsonl,
    );
  }

  /// 将JSONL中的`class`字段（字符串或数字）统一规范为字符串
  static String _normalizeClassName(dynamic value) {
    if (value == null) return "";
    if (value is String) return value;
    if (value is int) return value.toString();
    if (value is num) {
      return value == value.toInt() ? value.toInt().toString() : value.toString();
    }
    return value.toString();
  }

  void saveReadingData(){
    storage.setString("readingData", jsonEncode(readingData.toMap()));
  }

  Future<void> saveRecitationTextData() async {
    await storage.setString("recitationTextData", jsonEncode(recitationTextData.toMap()));
  }
}
