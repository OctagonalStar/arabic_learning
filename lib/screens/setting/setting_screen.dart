import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:arabic_learning/package_replacement/fake_dart_io.dart'
    if (dart.library.io) 'dart:io'
    as io;
import 'package:arabic_learning/core/version.dart' show versionIntToString;
import 'package:arabic_learning/theme/tokens.dart' show AppSpacing;

import 'package:arabic_learning/widgets/kit.dart'
    show SettingItem, SettingRedirectButton, SettingRow;
import 'package:arabic_learning/widgets/overlays.dart' show alert, showSnackBar;
import 'package:arabic_learning/widgets/feedback.dart' show LoadingIndicator;
import 'package:arabic_learning/models/config.dart' show Config, RegularConfig;
import 'package:arabic_learning/services/global_state.dart';
import 'package:arabic_learning/services/app_data.dart';
import 'package:arabic_learning/screens/setting/help_page.dart' show HelpPage;
import 'package:arabic_learning/screens/setting/debug_page.dart' show DebugPage;
import 'package:arabic_learning/screens/setting/about_page.dart' show AboutPage;
import 'package:arabic_learning/screens/setting/dict_manage_page.dart'
    show DictManagePage;
import 'package:arabic_learning/screens/setting/model_management_page.dart'
    show ModelManagementPage;
import 'package:arabic_learning/screens/setting/questions_setting_page.dart'
    show QuestionsSettingPage;
import 'package:arabic_learning/screens/setting/sync_page.dart'
    show DataSyncPage;
import 'package:arabic_learning/screens/setting/synonym_page.dart'
    show SynonymPage;
import 'package:arabic_learning/screens/learning/fsrs_screens.dart'
    show ForeFSRSSettingPage;
import 'package:arabic_learning/services/update_service.dart'
    show UpdateService, UpdateStage;
import 'package:arabic_learning/widgets/update_sheet.dart' show showUpdateSheet;

class SettingPage extends StatefulWidget {
  const SettingPage({super.key});
  @override
  State<SettingPage> createState() => _SettingPage();
}

class _SettingPage extends State<SettingPage> {
  @override
  Widget build(BuildContext context) {
    AppData appData = AppData();

    return Consumer<Global>(
      builder: (context, value, child) {
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840.0),
            child: ListView(
              children: [
                SettingItem(
                  title: "帮助",
                  children: [
                    SettingRedirectButton(
                      title: "常见问题",
                      icon: Icons.help,
                      target: HelpPage(),
                    ),
                  ],
                ),
                SettingItem(
                  title: "常规设置",
                  padding: EdgeInsets.all(8.0),
                  children: [
                    SettingRow(
                      leading: "主题颜色",
                      icon: Icons.color_lens,
                      note: appData.config.regular.dynamicColor
                          ? "动态取色开启时作为回退色"
                          : null,
                      end: DropdownButton<int>(
                        value: appData.config.regular.theme,
                        items: const [
                          DropdownMenuItem(value: 0, child: Text('樱粉')),
                          DropdownMenuItem(value: 1, child: Text('海蓝')),
                          DropdownMenuItem(value: 2, child: Text('草绿')),
                          DropdownMenuItem(value: 3, child: Text('金黄')),
                          DropdownMenuItem(value: 4, child: Text('柑橘')),
                          DropdownMenuItem(value: 5, child: Text('雅紫')),
                          DropdownMenuItem(value: 6, child: Text('木棕')),
                          DropdownMenuItem(value: 7, child: Text('冷灰')),
                          DropdownMenuItem(value: 8, child: Text('茶香')),
                          DropdownMenuItem(value: 9, child: Text('烟蓝')),
                          DropdownMenuItem(value: 10, child: Text('星青')),
                        ],
                        onChanged: (value) async {
                          context.read<Global>().uiLogger.info(
                            "更新主题颜色: $value",
                          );
                          context.read<Global>().patchConfig(
                            (Config config) => config.copyWith(
                              regular: config.regular.copyWith(theme: value),
                            ),
                          );
                        },
                      ),
                    ),
                    SettingRow(
                      leading: "深色模式",
                      icon: Icons.brightness_4,
                      note: "跟随系统 / 强制浅色 / 强制深色",
                      end: DropdownButton<int>(
                        value: appData.config.regular.themeMode,
                        items: const [
                          DropdownMenuItem(
                            value: RegularConfig.themeModeSystem,
                            child: Text('跟随系统'),
                          ),
                          DropdownMenuItem(
                            value: RegularConfig.themeModeLight,
                            child: Text('浅色'),
                          ),
                          DropdownMenuItem(
                            value: RegularConfig.themeModeDark,
                            child: Text('深色'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          context.read<Global>().uiLogger.info(
                            "更新深色模式: $value",
                          );
                          context.read<Global>().patchConfig(
                            (Config config) => config.copyWith(
                              regular: config.regular.copyWith(
                                themeMode: value,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    SettingRow(
                      leading: "动态取色",
                      icon: Icons.palette,
                      note: kIsWeb
                          ? "网页版不支持动态取色，将使用上方主题颜色"
                          : "使用系统壁纸/主题配色（Material You），不支持时回退到主题颜色",
                      end: Switch(
                        value: appData.config.regular.dynamicColor,
                        onChanged: kIsWeb
                            ? null
                            : (value) {
                                context.read<Global>().uiLogger.info(
                                  "更新动态取色设置: $value",
                                );
                                context.read<Global>().patchConfig(
                                  (Config config) => config.copyWith(
                                    regular: config.regular.copyWith(
                                      dynamicColor: value,
                                    ),
                                  ),
                                );
                              },
                      ),
                    ),
                    SettingRow(
                      leading: "使用 DoH 解析域名",
                      icon: Icons.dns,
                      note: kIsWeb ? "网页版由浏览器决定域名解析，不支持 DoH" : "通过 HTTPS 加密解析域名（DNS over HTTPS），可绕过部分网络的域名劫持或污染；DoH 不可用时自动回退到系统 DNS，开启后网络请求可能略有延迟",
                      end: Switch(
                        value: appData.config.regular.useDoh,
                        onChanged: kIsWeb
                            ? null
                            : (value) {
                                context.read<Global>().uiLogger.info(
                                  "更新 DoH 设置: $value",
                                );
                                context.read<Global>().patchConfig(
                                  (Config config) => config.copyWith(
                                    regular: config.regular.copyWith(
                                      useDoh: value,
                                    ),
                                  ),
                                );
                              },
                      ),
                    ),
                    SettingRow(
                      leading: "字体设置",
                      icon: Icons.font_download,
                      note: "若你的系统上阿语/中文字体异常，可在此更换备用",
                      end: DropdownButton<int>(
                        value: appData.config.regular.font,
                        items: [
                          DropdownMenuItem(value: 0, child: Text('默认字体')),
                          DropdownMenuItem(value: 1, child: Text('仅阿语使用备用字体')),
                          DropdownMenuItem(value: 2, child: Text('中阿均使用备用字体')),
                        ],
                        onChanged: (value) {
                          context.read<Global>().uiLogger.info(
                            "更新字体设置: $value",
                          );
                          if (value == 2 && kIsWeb) {
                            showSnackBar(context, "网页版加载中文字体需要较长时间，请先耐心等待");
                          }
                          context.read<Global>().patchConfig(
                            (Config config) => config.copyWith(
                              regular: config.regular.copyWith(font: value),
                            ),
                          );
                        },
                      ),
                    ),
                    if (kIsWeb)
                      SettingRow(
                        leading: "隐藏网页版右上角APP下载按钮",
                        icon: Icons.hide_source,
                        end: Switch(
                          value: AppData().config.regular.hideAppDownloadButton,
                          onChanged: (value) {
                            context.read<Global>().uiLogger.info(
                              "更新网页端APP下载按钮隐藏设置: $value",
                            );
                            context.read<Global>().patchConfig(
                              (Config config) => config.copyWith(
                                regular: config.regular.copyWith(
                                  hideAppDownloadButton: value,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
                SettingItem(
                  title: "学习设置",
                  children: [
                    SettingRedirectButton(
                      title: "题型配置",
                      icon: Icons.quiz,
                      target: QuestionsSettingPage(),
                    ),
                    SettingRedirectButton(
                      title: "同义词管理",
                      icon: Icons.sync_alt,
                      target: SynonymPage(),
                    ),
                    SettingRedirectButton(
                      title: "词库管理",
                      icon: Icons.library_books,
                      target: DictManagePage(),
                    ),
                    SettingRedirectButton(
                      title: "数据备份及同步",
                      icon: Icons.sync,
                      target: DataSyncPage(),
                    ),
                    SettingRedirectButton(
                      title: "复习配置",
                      icon: Icons.bookmark,
                      target: ForeFSRSSettingPage(forceChoosing: true),
                    ),
                    SettingRow(
                      leading: "允许算法推导的词根",
                      icon: Icons.account_tree_outlined,
                      note: "关闭时只使用词库明确标注的词根；开启后没有标注的词会按词形推导词根，"
                          "推导结果不一定准确。",
                      end: Switch(
                        value: appData.config.learning.deriveRoots,
                        onChanged: (bool value) {
                          context.read<Global>().uiLogger.info(
                            "更新词根推导设置: $value",
                          );
                          context.read<Global>().patchConfig(
                            (Config config) => config.copyWith(
                              learning: config.learning.copyWith(
                                deriveRoots: value,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    SettingRow(
                      leading: "无间隔词根",
                      icon: Icons.space_bar,
                      note: "开启后词根字母连写显示（كتب 而不是 ك ت ب），"
                          "作用于题目、选项、词根卡与词根总览；不影响词根身份与复习进度。",
                      end: Switch(
                        value: appData.config.learning.compactRoots,
                        onChanged: (bool value) {
                          context.read<Global>().uiLogger.info(
                            "更新词根显示设置: $value",
                          );
                          context.read<Global>().patchConfig(
                            (Config config) => config.copyWith(
                              learning: config.learning.copyWith(
                                compactRoots: value,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
                SettingItem(
                  title: "音频设置",
                  children: [
                    SettingRow(
                      leading: "选择文本转语音接口",
                      icon: Icons.api,
                      note: "默认使用系统自带的文本转语音接口，但有些厂商可能没有阿拉伯语支持。\n若使用\"神经网络合成语音\"，需先在\"模型管理\"下载或导入模型。",
                      end: const SizedBox(),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.xxs,
                        0,
                        AppSpacing.xxs,
                        AppSpacing.xs,
                      ),
                      child: DropdownMenu<int>(
                        initialSelection: appData.config.audio.audioSource,
                        expandedInsets: EdgeInsets.zero,
                        requestFocusOnTap: false,
                        label: const Text("语音接口"),
                        dropdownMenuEntries: <DropdownMenuEntry<int>>[
                          const DropdownMenuEntry<int>(
                            value: 0,
                            label: "系统文本转语音",
                          ),
                          const DropdownMenuEntry<int>(
                            value: 1,
                            label: "请求 TextReadTTS.com 的语音",
                          ),
                          DropdownMenuEntry<int>(
                            value: 2,
                            label: "神经网络合成语音",
                            enabled: AppData().modelTTSDownloaded,
                          ),
                        ],
                        onSelected: (int? value) {
                          if (value == null) return;
                          context.read<Global>().uiLogger.info(
                            "更新音频接口: $value",
                          );
                          if (value == 1) {
                            alert(
                              context,
                              "警告: \n来自\"TextReadTTS.com\"的音频不支持发音符号，且只能合成40字以内的文本。\n开启此功能请知悉。",
                            );
                          }
                          context.read<Global>().patchConfig(
                            (Config config) => config.copyWith(
                              audio: config.audio.copyWith(audioSource: value),
                            ),
                          );
                        },
                      ),
                    ),
                    SettingRow(
                      leading: "设置播放速度",
                      icon: Icons.speed,
                      note: "默认为 1.0，即正常播放速度。",
                      end: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          SizedBox(
                            width: 160.0,
                            child: Slider(
                              value: AppData().config.audio.playRate,
                              min: 0.5,
                              max: 1.5,
                              divisions: 10,
                              label: "${AppData().config.audio.playRate}",
                              onChanged: (value) {
                                setState(() {
                                  AppData().config = AppData().config.copyWith(
                                    audio: AppData().config.audio.copyWith(
                                      playRate: value,
                                    ),
                                  );
                                });
                              },
                              onChangeEnd: (value) {
                                context.read<Global>().uiLogger.info(
                                  "更新音频速度设置: $value",
                                );
                                context.read<Global>().updateSetting();
                              },
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xxs),
                          Text(
                            "${AppData().config.audio.playRate.toStringAsFixed(1)}x",
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ],
                      ),
                    ),
                    SettingRow(
                      leading: "自动播放发音",
                      icon: Icons.play_arrow,
                      note: "开启后将会在<学习>模块中，每进入阿译中选择题时阅读当前单词发音。",
                      end: Switch(
                        value: appData.config.audio.autoPlay,
                        onChanged: (value) {
                          context.read<Global>().uiLogger.info(
                            "更新自动发音设置: $value",
                          );
                          context.read<Global>().patchConfig(
                            (Config config) => config.copyWith(
                              audio: config.audio.copyWith(autoPlay: value),
                            ),
                          );
                        },
                      ),
                    ),
                    SettingRedirectButton(
                      title: "模型管理",
                      icon: Icons.model_training,
                      target: ModelManagementPage(),
                    ),
                  ],
                ),
                if (!kIsWeb && io.Platform.isAndroid)
                  ListenableBuilder(
                    listenable: UpdateService(),
                    builder: (context, child) => SettingItem(
                      title: "软件更新",
                      children: [
                        SettingRow(
                          leading: "自动检查更新",
                          icon: Icons.system_update,
                          note: "启动时在后台检查是否有新版本",
                          end: Switch(
                            value: appData.config.regular.autoCheckUpdate,
                            onChanged: (value) {
                              context.read<Global>().uiLogger.info(
                                "更新自动检查更新设置: $value",
                              );
                              context.read<Global>().patchConfig(
                                (Config config) => config.copyWith(
                                  regular: config.regular.copyWith(
                                    autoCheckUpdate: value,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        SettingRow(
                          leading: "接收预发布",
                          icon: Icons.science_outlined,
                          note: "开启后检查 GitHub 上的 alpha / rc 预发布版本（开发版）",
                          end: Switch(
                            value:
                                appData.config.regular.updateChannel ==
                                RegularConfig.updateChannelDev,
                            onChanged: (value) {
                              context.read<Global>().uiLogger.info(
                                "更新频道设置: $value",
                              );
                              context.read<Global>().patchConfig(
                                (Config config) => config.copyWith(
                                  regular: config.regular.copyWith(
                                    updateChannel: value
                                        ? RegularConfig.updateChannelDev
                                        : RegularConfig.updateChannelStable,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        SettingRow(
                          leading: "当前版本",
                          icon: Icons.info_outline,
                          end: Text(UpdateService().currentVersionLabel),
                        ),
                        const _CheckUpdateRow(),
                        if (appData.config.regular.skippedVersion != 0)
                          SettingRow(
                            leading:
                                "已跳过 ${versionIntToString(appData.config.regular.skippedVersion)}",
                            icon: Icons.visibility_off,
                            end: TextButton(
                              onPressed: () {
                                UpdateService().unskipVersion();
                              },
                              child: const Text("恢复提示"),
                            ),
                          ),
                      ],
                    ),
                  ),
                SettingItem(
                  title: "关于",
                  children: [
                    SettingRedirectButton(
                      title: "调试信息",
                      icon: Icons.bug_report,
                      target: DebugPage(),
                    ),
                    ListTile(
                      leading: Icon(
                        Icons.star_rounded,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text("项目地址"),
                      subtitle: const Text("去 GitHub 上点个 star~"),
                      trailing: const Icon(Icons.open_in_new),
                      onTap: () {
                        context.read<Global>().uiLogger.info("打开Github项目网站");
                        launchUrl(
                          Uri.parse(
                            "https://github.com/OctagonalStar/arabic_learning/",
                          ),
                        );
                      },
                    ),
                    SettingRedirectButton(
                      title: "关于本软件",
                      icon: Icons.adb,
                      target: AboutPage(),
                    ),
                  ],
                ),
                SizedBox(height: 150)
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 「检查更新」行：手动触发检查，命中新版本时弹出更新提示。
class _CheckUpdateRow extends StatefulWidget {
  const _CheckUpdateRow();

  @override
  State<_CheckUpdateRow> createState() => _CheckUpdateRowState();
}

class _CheckUpdateRowState extends State<_CheckUpdateRow> {
  bool _checking = false;

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    final UpdateService update = UpdateService();
    await update.check(manual: true);
    if (!mounted) return;
    setState(() => _checking = false);
    if (update.hasPendingUpdate) {
      await showUpdateSheet(context);
    } else if (update.stage == UpdateStage.error) {
      showSnackBar(context, "检查更新失败，请检查网络后重试");
    } else {
      showSnackBar(context, "已是最新版本");
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.refresh),
      title: const Text("检查更新"),
      subtitle: const Text("手动检查是否有新版本"),
      trailing: _checking
          ? const LoadingIndicator(size: 20, strokeWidth: 2)
          : const Icon(Icons.chevron_right),
      onTap: _checking ? null : _check,
    );
  }
}
