<!-- markdownlint-disable MD033 -->
# arabic_learning | Ar学

<p align="center">
    <img src="https://github.com/OctagonalStar/arabic_learning/actions/workflows/FlutterBuild.yml/badge.svg" alt="Flutter Build">
    <img src="https://img.shields.io/badge/License-AGPL_3.0-blue.svg" alt="License: AGPL-3.0">
</p>

一个跨平台的阿拉伯语 ~~背单词~~ 单词学习软件，支持 **Android / Windows / Linux / macOS / iOS / Web**。

## 功能

### 学习

- 选择课程进行单词学习
- 多种题型可自由配置与排序：单词卡片、中译阿选择题、阿译中选择题、拼写题、听力题
- 题型内/题型间/全局三级乱序
- 偏好易混词或同课词
- 单词卡片支持点击翻面：居中放大展开，查看词根、词性、复数、阴阳性、现在式、动名词等完整信息
- 首页「每日一词」：每天随机一个单词，点击可朗读

### 规律复习（FSRS）

> [!TIP]
> 你需要手动启用复习功能才会生效

- 基于 [FSRS](https://github.com/open-spaced-repetition/fsrs4anki) 算法的间隔重复复习
- 可自由配置期望提取率、评分限时（优秀/良好）
- 自我评级模式
- 每日单词推送，学习即加入复习计划
- 每日推送支持断点续传：中途退出后同日再次进入，可回到上次的卡片/答题进度
- 推送词可从指定分类中筛选
- 复习与每日推送支持多选题型，每个单词在所选题型中随机出题（两板块共用配置，独立于学习板块）
- 强化记忆循环：同一到期卡片在队列中交错出现最多 3 次

### 测试

- **自主听写**：配置播放速度/次数/间隔，听写期间不熄屏
- **局域网联机对战**：通过 WebRTC 实现，支持扫码/口令连接，双方实时 PK

### 阅读题

- 通过 AI API、AI Prompt 提示词或导入 JSON 新建阅读题
- 自定义文章主题、难度、题目生成数量
- 支持阅读理解与完形填空
- 可切换是否要求完整发音符号
- 结果页展示每题正确答案与解析，列表显示历史正确率

### 词库管理

- 从 GitHub 多源在线下载词库（[@JYinherit 词库](https://github.com/JYinherit/Arabiclearning)、[@OctagonalStar 词库数据集](https://github.com/OctagonalStar/arabic_chinese_edu_words_dataset)）
- 本地 JSON / JSONL 文件导入
- 词汇总览：按词库-课程分级展示，支持网格列数自定义
- 词汇查找：阿语/中文双向搜索，支持词根精确匹配（空格分隔）、BK 树模糊匹配与编辑距离容错；中文释义按「，；,;、」分段建索引；可开关实时检索
- 同义词管理：答题时可将易混选项标记为「同义/不同」，并在设置中查看与管理标记

### 数据同步

- **WebDAV** 远程备份与恢复
- 本地数据导出/导入（JSON 文件）

### 音频与 TTS

- 系统 TTS / 在线 TTS（TextReadTTS.com）/ 神经网络语音合成（sherpa-onnx VITS）
- 播放速度可调（0.5x – 1.5x）
- 自动播放发音（学习中进入阿译中选择题时自动朗读）

### 个性化

- 多种主题色
- Material 3（M3 / Material You）设计
- 动态取色（Android/桌面支持，Web 自动回退主题色）
- 深色模式（跟随系统 / 强制浅色 / 强制深色）
- 备用字体（阿语 Vazirmatn / 中文 NotoSansSC）

### 统计

- 连胜天数
- 已学词汇
- 待复习数量
- 词库单词总数

## 平台

| 平台 | 支持 |
| ------ | ------ |
| Android | ✅ |
| Windows | ✅ |
| Linux | ✅ (请自行构建) |
| macOS | ✅ (请自行构建) |
| iOS | ✅ ~~无签名 IPA（需自行签名后安装）~~ 由于Xcode的限制不再提供IPA，你需要在Mac电脑上自行构建 |
| Web | ✅ [在线体验](https://octagonalstar.github.io/arabic_learning/) |

> 网页版为最新构建版，相对于软件版本可能有更多功能和更多 bug。
>
> iOS的构建方法请参阅 [flutter官方教程](https://docs.flutter.dev/deployment/ios)。
> 项目作者本人没有iOS开发证书，也没有Mac，也暂无计划上架App Store。

## 技术栈

- **框架**：Flutter/Dart
- **状态管理**：Provider（仅全局 `Global`，其余为单例服务）
- **复习算法**：FSRS
- **音频**：flutter_tts / just_audio / sherpa_onnx
- **联机**：flutter_webrtc
- **同步**：webdav_client
- **搜索**：自研 BK 树 + 字符倒排索引 + 阿拉伯语词干提取（词根匹配）
- **存储**：shared_preferences（设置 / 词库）+ SQLite（复习卡片等高频写入数据，仅原生端，通过 drift）+ idb_shim（Web IndexedDB）
- **动态取色**：dynamic_color

## 构建

> 使用 Flutter **3.50.1**（Dart SDK `^3.13.0`）；Android 构建另需 AGP **9.1.0** / Gradle **9.3.1**。

```bash
flutter pub get
flutter run
```

iOS 仅提供无签名构建（需 macOS）：`flutter build ios --release --no-codesign`，产物为 `build/ios/iphoneos/Runner.app`；CI 会把它打包成 `Payload/` 结构的 `ios-unsigned.ipa`，安装需自行签名。

各平台构建产物参见 GitHub Releases 和 GitHub Actions。

## 许可证

[AGPL-3.0](LICENSE)

Copyright (C) 2025-2026 OctagonalStar
